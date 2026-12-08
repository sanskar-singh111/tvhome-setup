// A text field for glass: darker than the panel, 1 px edge, white text, white caret, white focus ring.
import 'package:flutter/material.dart'
    show TextField, InputDecoration, InputBorder, TextSelectionTheme, TextSelectionThemeData;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'tokens.dart';

class GlassField extends StatefulWidget {
  const GlassField({
    super.key,
    required this.controller,
    required this.hint,
    this.onSubmitted,
    this.onChanged,
    this.keyboardType,
    this.inputFormatters,
    this.width,
    this.autofocus = false,
    this.semanticLabel,
    this.obscure = false,
  });

  final TextEditingController controller;

  /// An example of what to type, shown faint (white at [Palette.fieldHint]'s strength, light weight) so it never reads
  /// as something already typed. It goes as soon as anything is typed.
  final String hint;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final double? width;
  final bool autofocus;
  final String? semanticLabel;

  /// For a secret: shown as dots, never suggested, corrected or remembered by the keyboard.
  final bool obscure;

  @override
  State<GlassField> createState() => _GlassFieldState();
}

class _GlassFieldState extends State<GlassField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      height: Sizes.minTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Palette.cardFill,
          borderRadius: BorderRadius.circular(Radii.field),
          border: Border.all(
            color: _focus.hasFocus ? Palette.white : Palette.cardBorder,
            width: _focus.hasFocus ? 1.5 : 1,
          ),
        ),
        child: TextSelectionTheme(
          data: const TextSelectionThemeData(cursorColor: Palette.white, selectionColor: Color(0x66FFFFFF)),
          child: TextField(
            controller: widget.controller,
            focusNode: _focus,
            autofocus: widget.autofocus,
            onSubmitted: widget.onSubmitted,
            onChanged: widget.onChanged,
            keyboardType: widget.keyboardType,
            inputFormatters: widget.inputFormatters,
            obscureText: widget.obscure,
            autocorrect: !widget.obscure,
            enableSuggestions: !widget.obscure,
            enableIMEPersonalizedLearning: !widget.obscure,
            style: Type.body,
            cursorColor: Palette.white,
            // Room for the field's own box below the text, and the sheet's fade, when the keyboard brings it into view.
            scrollPadding: const EdgeInsets.all(56),
            decoration: InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
              hintText: widget.hint,
              hintStyle: Type.body.copyWith(
                color: Palette.fieldHint,
                fontVariations: const [FontVariation.weight(300)],
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              semanticCounterText: widget.semanticLabel,
            ),
          ),
        ),
      ),
    );
  }
}
