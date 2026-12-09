"""Account-scoped durable handoff. Ambiguous external effects are never replayed."""
import hashlib
import json
import os
import sqlite3
import threading
import time


class InboxWriteError(RuntimeError):
    pass


class Inbox:
    def __init__(self, directory, account):
        os.makedirs(directory, exist_ok=True)
        name = hashlib.sha256(str(account).encode()).hexdigest()[:24]
        self.lock = threading.RLock()
        self.db = sqlite3.connect(os.path.join(directory, name + '.sqlite'), check_same_thread=False)
        self.db.execute('PRAGMA journal_mode=WAL')
        self.db.execute('PRAGMA synchronous=FULL')
        self.db.execute('PRAGMA secure_delete=ON')
        self.db.execute("CREATE TABLE IF NOT EXISTS inbox (id TEXT PRIMARY KEY, body TEXT, state TEXT, at REAL)")
        with self.db:
            self.db.execute("UPDATE inbox SET state='uncertain',body=NULL WHERE state='sending'")
            self.db.execute("UPDATE inbox SET state='pending' WHERE state='processing'")
        self.active = set()
        self.deferred = {}

    def accept(self, msg):
        try:
            identity = [msg.get(k) for k in ('username', 'shard', 'local_id', 'sort_seq')]
            if identity[2] is None:
                raise ValueError('missing message identity')
            key = hashlib.sha256(json.dumps(identity, ensure_ascii=False).encode()).hexdigest()
            body = json.dumps(msg, ensure_ascii=False)
            with self.lock, self.db:
                self.db.execute("INSERT OR IGNORE INTO inbox VALUES (?,?,'pending',?)", (key, body, time.time()))
            return key
        except Exception as exc:
            raise InboxWriteError(type(exc).__name__) from exc

    def pending(self, limit=100):
        with self.lock:
            for key, state in list(self.deferred.items()):
                self.transition([key], state)
                self.deferred.pop(key, None)
            rows = self.db.execute("SELECT id,body FROM inbox WHERE state='pending' ORDER BY at,rowid LIMIT ?", (limit + len(self.active),)).fetchall()
            result = []
            for key, body in rows:
                if key not in self.active:
                    msg = json.loads(body)
                    msg['_inbox_ids'] = [key]
                    result.append(msg)
                    self.active.add(key)
                    if len(result) >= limit:
                        break
            return result

    def transition(self, ids, state):
        if not ids:
            return
        with self.lock, self.db:
            for key in ids:
                if state in ('done', 'expired', 'uncertain'):
                    self.db.execute('UPDATE inbox SET state=?,body=NULL WHERE id=?', (state, key))
                    self.active.discard(key)
                else:
                    self.db.execute('UPDATE inbox SET state=? WHERE id=?', (state, key))

    def defer(self, ids, state):
        with self.lock:
            for key in ids:
                self.deferred[key] = state
            self.active.difference_update(ids)

    def release(self, ids):
        with self.lock:
            self.active.difference_update(ids)

    def snapshot(self):
        with self.lock:
            return dict(self.db.execute('SELECT state,COUNT(*) FROM inbox GROUP BY state').fetchall())

    def prune(self, retention=7 * 86400):
        with self.lock, self.db:
            self.db.execute("DELETE FROM inbox WHERE body IS NULL AND at < ?", (time.time() - retention,))
        with self.lock:
            self.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")


def durable_listener(base, log=None):
    class DurableListener(base):
        def add_listener(self, user, callback):
            # Newly discovered chats must include the message that created the
            # session. Initial startup retains upstream watermark semantics.
            if getattr(self, '_thread', None) is not None and user not in self._watermark:
                self._watermark[user] = 0
            return super().add_listener(user, callback)

        def _run_callbacks(self, cbs, msg):
            # The upstream commits even after retries exhaust. A failed durable
            # write must block this chat until storage recovers or shutdown.
            failures = 0
            while not self._stop.is_set():
                try:
                    for cb in cbs:
                        cb(msg, self)
                    return True
                except InboxWriteError:
                    failures += 1
                    if log and (failures == 1 or failures % 60 == 0):
                        log('本地收件写入失败，暂停该会话水位确认并重试（%d 次）' % failures)
                    self._stop.wait(1)
            # The worker must not commit a failed handoff during shutdown.
            raise RuntimeError('durable handoff interrupted')
    return DurableListener
