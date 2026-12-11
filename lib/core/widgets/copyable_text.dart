import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Builds the copied text only on demand, so large log exports stay cheap.
class CopyTextButton extends StatelessWidget {
  const CopyTextButton({
    super.key,
    required this.textToCopy,
    this.tooltip = 'Copy message',
    this.confirmation = 'Copied to clipboard',
    this.enabled = true,
  });

  final String Function() textToCopy;
  final String tooltip;
  final String confirmation;
  final bool enabled;

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var feedback = confirmation;
    try {
      await Clipboard.setData(ClipboardData(text: textToCopy()));
    } on Object {
      feedback = 'Could not copy to the clipboard. Try selecting the text.';
    }
    if (!context.mounted || messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(feedback)));
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    icon: const Icon(Icons.copy_outlined),
    onPressed: enabled ? () => _copy(context) : null,
  );
}

/// Select part of a message, or copy its complete unmodified text in one tap.
class CopyableText extends StatelessWidget {
  const CopyableText(
    this.text, {
    super.key,
    this.style,
    this.copyTooltip = 'Copy message',
  });

  final String text;
  final TextStyle? style;
  final String copyTooltip;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: SelectableText(text, style: style)),
      CopyTextButton(
        textToCopy: () => text,
        tooltip: copyTooltip,
        enabled: text.isNotEmpty,
      ),
    ],
  );
}
