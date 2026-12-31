import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

class ShareImageButton extends StatefulWidget {
  const ShareImageButton({
    super.key,
    required this.label,
    required this.fileName,
    required this.load,
    this.loadText,
    this.color,
    this.text,
  });

  final Color? color;
  final String label;
  final String fileName;
  final String? text;
  final Future<Uint8List> Function() load;
  final Future<String> Function()? loadText;

  @override
  State<ShareImageButton> createState() => _ShareImageButtonState();
}

class _ShareImageButtonState extends State<ShareImageButton> {
  bool _busy = false;

  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      final box = context.findRenderObject()! as RenderBox;
      final origin = box.localToGlobal(Offset.zero) & box.size;
      if (widget.loadText != null) {
        final caption = await widget.loadText!();
        if (!mounted) return;
        await SharePlus.instance.share(
          ShareParams(
            text: caption,
            sharePositionOrigin: origin,
          ),
        );
        return;
      }
      final bytes = await widget.load();
      if (!mounted) return;
      final name = widget.fileName;
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              bytes,
              mimeType: name.endsWith('.png') ? 'image/png' : 'image/jpeg',
            ),
          ],
          fileNameOverrides: [name],
          sharePositionOrigin: origin,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not share the image. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon =
        _busy
            ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
            : const Icon(Icons.share_outlined);
    final text = widget.text;
    if (text != null) {
      return Tooltip(
        message: widget.label,
        child: TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: widget.color),
          onPressed: _busy ? null : _share,
          icon: icon,
          label: Text(text),
        ),
      );
    }
    return IconButton(
      tooltip: widget.label,
      color: widget.color,
      onPressed: _busy ? null : _share,
      icon: icon,
    );
  }
}
