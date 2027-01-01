import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'aadhaar_validator.dart';

/// Lightweight Aadhaar input field with live inline Verhoeff checksum feedback.
/// Rebuilds only itself via [ValueListenableBuilder] to avoid dialog lag.
class AadhaarInputField extends StatelessWidget {
  const AadhaarInputField({
    super.key,
    required this.controller,
    required this.decorationBuilder,
    this.style,
  });

  final TextEditingController controller;
  final InputDecoration Function(String? errorText, bool valid) decorationBuilder;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final err = AadhaarValidator.errorText(value.text);
        final valid = value.text.trim().isNotEmpty && err == null;
        return TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(12),
          ],
          style: style,
          decoration: decorationBuilder(err, valid),
        );
      },
    );
  }
}
