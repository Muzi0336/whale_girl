import unittest
from unittest import mock

from bridge_linux import x11
from bridge_linux.x11 import X11WindowController, X11WindowError, map_atspi_bounds


class BridgeLinuxX11Tests(unittest.TestCase):
    def test_atspi_bounds_are_mapped_to_scaled_physical_window(self):
        mapped = map_atspi_bounds(
            (50, 32, 610, 464),
            (591, 450, 48, 29),
            (134, 78, 1176, 962),
        )
        self.assertEqual(mapped, (1177, 945, 93, 60))

    def test_non_uniform_scale_is_rejected(self):
        with self.assertRaises(X11WindowError) as caught:
            map_atspi_bounds(
                (50, 32, 610, 464),
                (591, 450, 48, 29),
                (134, 78, 1176, 800),
            )
        self.assertEqual(caught.exception.code, "coordinate_scale_mismatch")

    def test_mapped_button_must_remain_inside_physical_window(self):
        with self.assertRaises(X11WindowError) as caught:
            map_atspi_bounds(
                (50, 32, 610, 464),
                (650, 450, 48, 29),
                (134, 78, 1176, 962),
            )
        self.assertEqual(caught.exception.code, "coordinate_outside_window")

    def test_find_main_window_filters_by_pid_and_title(self):
        controller = X11WindowController()
        with mock.patch.object(x11, "client_window_ids", return_value=(1, 2)), \
             mock.patch.object(
                 x11,
                 "window_info",
                 side_effect=[
                     x11.WindowInfo(1, 100, "微信", (0, 0, 100, 100)),
                     x11.WindowInfo(2, 200, "微信", (0, 0, 100, 100)),
                 ],
             ):
            self.assertEqual(controller.find_main_window(200, "微信").xid, 2)

    def test_activate_requires_matching_active_xid(self):
        controller = X11WindowController()
        info = x11.WindowInfo(55, 200, "微信", (10, 20, 300, 400))
        fake_window = mock.Mock()
        with mock.patch.object(x11, "_gdk_window", return_value=fake_window), \
             mock.patch.object(x11, "active_xid", side_effect=[44, 44, 55]), \
             mock.patch.object(x11, "window_info", return_value=info):
            self.assertEqual(controller.activate(info, timeout=0.2), info)
        fake_window.show.assert_called_once()
        fake_window.raise_.assert_called_once()
        fake_window.focus.assert_called_once()


if __name__ == "__main__":
    unittest.main()
