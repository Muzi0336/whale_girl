import 'package:material_ui/material_ui.dart';

import '../../data/config/launcher_ui_config.dart';
import '../../data/theme/launcher_theme_package.dart' show LauncherChromeTokens;
import '../tokens/launcher_tokens.dart';
import '../../app/launcher_theme.dart' show LauncherTheme;

class H1 extends StatelessWidget {
  const H1(this.text, {super.key, this.color, this.maxLines});
  final String text;
  final Color? color;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    return Text(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: TextStyle(
        color: color ?? c.text,
        fontSize: LauncherTokens.h1,
        fontWeight: FontWeight.w700,
        height: 1.15,
        letterSpacing: -0.3,
        shadows: _textHalo(context, color ?? c.text),
      ),
    );
  }
}

class H2 extends StatelessWidget {
  const H2(this.text, {super.key, this.color, this.maxLines});
  final String text;
  final Color? color;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    return Text(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: TextStyle(
        color: color ?? c.text,
        fontSize: LauncherTokens.h2,
        fontWeight: FontWeight.w600,
        shadows: _textHalo(context, color ?? c.text),
      ),
    );
  }
}

class Label extends StatelessWidget {
  const Label(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    return Text(
      text,
      style: TextStyle(
        color: color ?? c.text2,
        fontSize: LauncherTokens.label,
        fontWeight: FontWeight.w600,
        shadows: _textHalo(context, color ?? c.text2),
      ),
    );
  }
}

class Small extends StatelessWidget {
  const Small(this.text,
      {super.key, this.color, this.maxLines, this.textAlign});
  final String text;
  final Color? color;
  final int? maxLines;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    return Text(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      textAlign: textAlign,
      style: TextStyle(
        color: color ?? c.muted,
        fontSize: LauncherTokens.small,
        height: 1.45,
        shadows: _textHalo(context, color ?? c.muted),
      ),
    );
  }
}

class ValueText extends StatelessWidget {
  const ValueText(this.text, {super.key, this.color, this.bold = true});
  final String text;
  final Color? color;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    return Text(
      text,
      style: TextStyle(
        color: color ?? c.text,
        fontSize: LauncherTokens.value,
        fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
        shadows: _textHalo(context, color ?? c.text),
      ),
    );
  }
}

class LauncherCard extends StatelessWidget {
  const LauncherCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.margin = EdgeInsets.zero,
    this.color,
    this.borderColor,
    this.radius = LauncherTokens.radiusCard,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? color;
  final Color? borderColor;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    final tokens = LauncherTheme.of(context).tokens;
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? c.cardBg,
        border: Border.all(color: borderColor ?? c.cardBorder),
        borderRadius: BorderRadius.circular(tokens.radius(radius)),
      ),
      child: child,
    );
  }
}

class LauncherChip extends StatelessWidget {
  const LauncherChip({
    super.key,
    required this.label,
    this.selected = false,
    this.icon,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
  });

  final String label;
  final bool selected;
  final IconData? icon;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    final tokens = LauncherTheme.of(context).tokens;
    final fg = selected ? c.text : c.text2;
    return Material(
      color: selected ? c.accentDim : c.chipBg,
      borderRadius: BorderRadius.circular(
        tokens.radius(LauncherTokens.radiusChip),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(
          tokens.radius(LauncherTokens.radiusChip),
        ),
        child: Container(
          padding: _scalePadding(padding, tokens),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(
              tokens.radius(LauncherTokens.radiusChip),
            ),
            border: Border.all(
                color: selected ? c.accent.withValues(alpha: 0.55) : c.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(icon, size: 14, color: fg),
                const SizedBox(width: 6),
              ],
              Text(label,
                  style: TextStyle(color: fg, fontSize: LauncherTokens.body)),
            ],
          ),
        ),
      ),
    );
  }
}

enum LauncherButtonKind { primary, ghost, top }

class LauncherButton extends StatelessWidget {
  const LauncherButton(
    this.label, {
    super.key,
    this.onPressed,
    this.kind = LauncherButtonKind.ghost,
    this.icon,
    this.padding,
    this.minWidth,
    this.danger = false,
    this.showLabel = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final LauncherButtonKind kind;
  final IconData? icon;
  final EdgeInsetsGeometry? padding;
  final double? minWidth;
  final bool danger;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    final tokens = LauncherTheme.of(context).tokens;
    final enabled = onPressed != null;
    Color bg;
    Color fg;
    double radius;
    switch (kind) {
      case LauncherButtonKind.primary:
        bg = c.primaryBg;
        fg = c.primaryFg;
        radius = LauncherTokens.radiusButton;
      case LauncherButtonKind.top:
        bg = Colors.transparent;
        fg = c.text2;
        radius = LauncherTokens.radiusTopButton;
      case LauncherButtonKind.ghost:
        bg = c.ghostBg;
        fg = danger ? c.bad : c.text2;
        radius = LauncherTokens.radiusButton;
    }
    final edge = padding ??
        (kind == LauncherButtonKind.top
            ? LauncherTokens.padTopButton
            : kind == LauncherButtonKind.primary
                ? LauncherTokens.padPrimary
                : LauncherTokens.padGhost);
    final scaledEdge = _scalePadding(edge, tokens);
    final scaledRadius = tokens.radius(radius);
    return Opacity(
      opacity: enabled ? 1 : 0.43,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(scaledRadius),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(scaledRadius),
          hoverColor: kind == LauncherButtonKind.primary
              ? c.primaryHover
              : c.ghostHover,
          child: Container(
            constraints: BoxConstraints(minWidth: minWidth ?? 0, minHeight: 31),
            padding: scaledEdge,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(scaledRadius),
              border: kind == LauncherButtonKind.top
                  ? null
                  : Border.all(
                      color: kind == LauncherButtonKind.primary
                          ? c.primaryBg
                          : c.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (icon != null) ...<Widget>[
                  Icon(icon, size: 15, color: fg),
                  const SizedBox(width: 6),
                ],
                if (showLabel)
                  Text(
                    label,
                    style: TextStyle(
                      color: fg,
                      fontSize: LauncherTokens.control,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class LauncherField extends StatelessWidget {
  const LauncherField({
    super.key,
    this.controller,
    this.hint,
    this.label,
    this.obscure = false,
    this.maxLines = 1,
    this.minLines,
    this.onChanged,
    this.keyboardType,
    this.suffix,
  });

  final TextEditingController? controller;
  final String? hint;
  final String? label;
  final bool obscure;
  final int maxLines;
  final int? minLines;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (label != null) ...<Widget>[
          Label(label!),
          const SizedBox(height: 7),
        ],
        TextField(
          controller: controller,
          obscureText: obscure,
          maxLines: obscure ? 1 : maxLines,
          minLines: obscure ? 1 : minLines,
          onChanged: onChanged,
          keyboardType: keyboardType,
          style: TextStyle(
            color: LauncherTheme.of(context).colors.text,
            fontSize: LauncherTokens.field,
          ),
          decoration: InputDecoration(hintText: hint, suffixIcon: suffix),
        ),
      ],
    );
  }
}

class LauncherCheckbox extends StatelessWidget {
  const LauncherCheckbox({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
    this.enabled = true,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: InkWell(
        onTap: enabled ? () => onChanged?.call(!value) : null,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: value ? c.accent : Colors.transparent,
                  border: Border.all(color: value ? c.accent : c.idle),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: value ? Icon(Icons.check, size: 12, color: c.bg) : null,
              ),
              const SizedBox(width: 7),
              Flexible(child: Small(label, color: c.text2)),
            ],
          ),
        ),
      ),
    );
  }
}

class LauncherCombo extends StatelessWidget {
  const LauncherCombo({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.width,
    this.enabled = true,
  });

  final String value;
  final List<String> items;
  final ValueChanged<String?>? onChanged;
  final double? width;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    return SizedBox(
      width: width,
      height: 32,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: items.contains(value) ? value : null,
          hint: Text('请选择',
              style: TextStyle(color: c.dim, fontSize: LauncherTokens.body)),
          isExpanded: true,
          dropdownColor: c.popupBg,
          borderRadius: BorderRadius.circular(LauncherTokens.radiusField),
          padding: const EdgeInsets.symmetric(horizontal: 11),
          icon: Icon(Icons.keyboard_arrow_down, size: 16, color: c.muted),
          style: TextStyle(color: c.text, fontSize: LauncherTokens.body),
          items: items
              .map((item) => DropdownMenuItem<String>(
                    value: item,
                    child: Text(item, overflow: TextOverflow.ellipsis),
                  ))
              .toList(),
          onChanged: enabled ? onChanged : null,
        ),
      ),
    );
  }
}

class LauncherExpander extends StatefulWidget {
  const LauncherExpander({
    super.key,
    required this.title,
    required this.child,
    this.initiallyExpanded = false,
    this.trailing,
  });

  final String title;
  final Widget child;
  final bool initiallyExpanded;
  final Widget? trailing;

  @override
  State<LauncherExpander> createState() => _LauncherExpanderState();
}

class _LauncherExpanderState extends State<LauncherExpander> {
  late bool _open = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        InkWell(
          onTap: () => setState(() => _open = !_open),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: <Widget>[
                Expanded(child: ValueText(widget.title, bold: false)),
                if (widget.trailing != null) widget.trailing!,
                const SizedBox(width: 8),
                AnimatedRotation(
                  turns: _open ? 0.5 : 0,
                  duration: const Duration(milliseconds: 160),
                  child:
                      Icon(Icons.keyboard_arrow_down, size: 18, color: c.muted),
                ),
              ],
            ),
          ),
        ),
        AnimatedCrossFade(
          firstChild: const SizedBox(width: double.infinity),
          secondChild: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: widget.child,
          ),
          crossFadeState:
              _open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
          duration: const Duration(milliseconds: 180),
          sizeCurve: Curves.easeOutCubic,
        ),
      ],
    );
  }
}

class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const <Widget>[],
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        H1(title),
        if (subtitle != null) ...<Widget>[
          const SizedBox(height: 6),
          Small(subtitle!, maxLines: 2),
        ],
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final stackActions = actions.isNotEmpty && constraints.maxWidth < 920;
        if (stackActions) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              heading,
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: actions,
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(child: heading),
            if (actions.isNotEmpty) ...<Widget>[
              const SizedBox(width: 16),
              Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          ],
        );
      },
    );
  }
}

class StatusCard extends StatelessWidget {
  const StatusCard({
    super.key,
    required this.label,
    required this.value,
    this.meta = '',
    this.state = 'idle',
  });

  final String label;
  final String value;
  final String meta;
  final String state;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    final dot = switch (state) {
      'ok' => c.ok,
      'warn' => c.warn,
      'bad' => c.bad,
      _ => c.idle,
    };
    return LauncherCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Small(label),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: TextStyle(
              color: c.text,
              fontSize: 19,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 5),
          Small(meta.isEmpty ? '—' : meta, maxLines: 1),
        ],
      ),
    );
  }
}

class PageScroll extends StatelessWidget {
  const PageScroll({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final tokens = LauncherTheme.of(context).tokens;
    return Scrollbar(
      child: SingleChildScrollView(
        padding: _scalePadding(
          padding ?? LauncherTokens.pagePadding,
          tokens,
        ),
        child: child,
      ),
    );
  }
}

class FieldRow extends StatelessWidget {
  const FieldRow({
    super.key,
    required this.label,
    required this.child,
    this.width,
    this.note,
  });

  final String label;
  final Widget child;
  final double? width;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: width ?? 118,
          child: Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Label(label),
          ),
        ),
        Expanded(child: child),
        if (note != null) ...<Widget>[
          const SizedBox(width: 12),
          SizedBox(
            width: 140,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Small(note!),
            ),
          ),
        ],
      ],
    );
  }
}

Future<bool> showAppDialog(
  BuildContext context, {
  required String title,
  required String body,
  String confirm = '确定',
  String cancel = '取消',
  bool danger = false,
}) async {
  final c = LauncherTheme.of(context).colors;
  final tokens = LauncherTheme.of(context).tokens;
  final themed = !danger;
  final surface = themed ? tokens.dialogSurface ?? c.popupBg : c.popupBg;
  final border = themed ? tokens.dialogBorder ?? c.cardBorder : c.cardBorder;
  final result = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(28),
      child: Container(
        width: 460,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: surface,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(tokens.dialogCornerBase),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            H2(title),
            const SizedBox(height: 12),
            SelectableText(
              body,
              style: TextStyle(
                  color: c.text2, fontSize: LauncherTokens.body, height: 1.55),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                LauncherButton(cancel,
                    onPressed: () => Navigator.pop(dialogContext, false)),
                const SizedBox(width: 8),
                LauncherButton(
                  confirm,
                  kind: LauncherButtonKind.primary,
                  danger: danger,
                  onPressed: () => Navigator.pop(dialogContext, true),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  return result ?? false;
}

EdgeInsetsGeometry _scalePadding(
  EdgeInsetsGeometry value,
  LauncherChromeTokens tokens,
) {
  if ((tokens.spacingScale - 1).abs() < 0.001) return value;
  if (value is EdgeInsets) {
    return EdgeInsets.fromLTRB(
      value.left * tokens.spacingScale,
      value.top * tokens.spacingScale,
      value.right * tokens.spacingScale,
      value.bottom * tokens.spacingScale,
    );
  }
  if (value is EdgeInsetsDirectional) {
    return EdgeInsetsDirectional.fromSTEB(
      value.start * tokens.spacingScale,
      value.top * tokens.spacingScale,
      value.end * tokens.spacingScale,
      value.bottom * tokens.spacingScale,
    );
  }
  return value;
}

List<Shadow>? _textHalo(BuildContext context, Color color) {
  final config = LauncherTheme.of(context).config;
  if (config is! LauncherUiConfig || config.backdrop == '') return null;
  if (config.textHalo != true) return null;
  final darkText = color.computeLuminance() > 0.5;
  return <Shadow>[
    Shadow(
      blurRadius: 4,
      color: darkText
          ? Colors.black.withValues(alpha: 0.40)
          : Colors.white.withValues(alpha: 0.36),
    ),
  ];
}
