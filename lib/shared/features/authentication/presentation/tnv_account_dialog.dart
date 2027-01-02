import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_brand.dart';

class TnvAccountDialog extends StatefulWidget {
  const TnvAccountDialog({super.key, required this.submit});
  final Future<bool> Function(Map<String, String>) submit;

  @override
  State<TnvAccountDialog> createState() => _TnvAccountDialogState();
}

class _TnvAccountDialogState extends State<TnvAccountDialog> {
  final form = GlobalKey<FormState>();
  final values = <String, String>{};
  bool busy = false;
  String? error;
  final visible = <String>{};

  Future<void> send() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final approved = await widget.submit(Map.of(values));
      if (mounted)
        Navigator.pop(context, (login: values['login']!, approved: approved));
    } catch (e) {
      if (!mounted) return;
      final status = e is DioException ? e.response?.statusCode : null;
      setState(() {
        busy = false;
        error = switch (status) {
          409 => 'Username already registered or awaiting approval.',
          400 => 'Check your account details and try again.',
          429 => 'Too many requests. Please try again later.',
          _ => 'Could not submit. Check your connection and try again.',
        };
      });
    }
  }

  Widget field(String key, String label, IconData icon, {bool secret = false}) {
    final hidden = secret && !visible.contains(key);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        enabled: !busy,
        keyboardType: key == 'email' ? TextInputType.emailAddress : null,
        autofillHints: key == 'email' ? const [AutofillHints.email] : null,
        obscureText: hidden,
        autocorrect: false,
        enableSuggestions: !secret,
        textInputAction:
            key == 'confirmPassword'
                ? TextInputAction.done
                : TextInputAction.next,
        onChanged: (text) => values[key] = secret ? text : text.trim(),
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
          prefixIcon: Icon(icon, size: 19),
          errorMaxLines: 3,
          helperText: key == 'password' ? 'At least 12 characters' : null,
          suffixIcon:
              !secret
                  ? null
                  : IconButton(
                    tooltip: hidden ? 'Show password' : 'Hide password',
                    icon: Icon(
                      hidden
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 19,
                    ),
                    onPressed:
                        () => setState(() {
                          if (hidden) {
                            visible.add(key);
                          } else {
                            visible.remove(key);
                          }
                        }),
                  ),
        ),
        validator: (raw) {
          final text = raw?.trim() ?? '';
          if (text.isEmpty) return 'Required';
          if (key == 'name' && text.length > 160)
            return 'Use up to 160 characters';
          if (key == 'login' &&
              !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._@-]{0,119}$').hasMatch(text)) {
            return 'Start with a letter or number. Use letters, numbers, dots, _, @ or -.';
          }
          if (key == 'email' &&
              (text.length > 254 ||
                  !RegExp(
                    r'^[^\s@]+@[^\s@.]+(?:\.[^\s@.]+)+$',
                  ).hasMatch(text))) {
            return 'Enter a valid email address';
          }
          if (key == 'password' &&
              (raw!.length < 12 || utf8.encode(raw).length > 72)) {
            return 'Use at least 12 characters and at most 72 bytes';
          }
          if (key == 'confirmPassword' && raw != values['password'])
            return 'Passwords do not match';
          return null;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      scrollable: true,
      title: const Text('Request TNV account'),
      content: SizedBox(
        width: 380,
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              field('name', 'Full name', Icons.person_outline),
              field('login', 'Username', Icons.alternate_email),
              field('email', 'Email ID', Icons.email_outlined),
              DropdownButtonFormField<String>(
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Role',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: 'HO', child: Text('HO')),
                  DropdownMenuItem(
                    value: 'BRAND_MANAGER',
                    child: Text('Brand Manager'),
                  ),
                  DropdownMenuItem(
                    value: 'ASM',
                    child: Text('Area Sales Manager (ASM)'),
                  ),
                ],
                onChanged:
                    busy
                        ? null
                        : (role) {
                          if (role != null) values['role'] = role;
                        },
                validator: (role) => role == null ? 'Select your role' : null,
              ),
              const SizedBox(height: 12),
              field('password', 'Password', Icons.lock_outline, secret: true),
              field(
                'confirmPassword',
                'Re-enter password',
                Icons.lock_outline,
                secret: true,
              ),
              if (error != null)
                Text(error!, style: const TextStyle(color: loackerRed)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: loackerRed),
          onPressed: busy ? null : send,
          child: Text(busy ? 'Submitting…' : 'Submit for approval'),
        ),
      ],
    ),
  );
}
