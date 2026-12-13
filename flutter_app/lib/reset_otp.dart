import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// One native editing buffer keeps mobile autofill, paste and backspace intact.
/// The six visible cells use its caret position as their focus indicator.
class ResetOtp extends StatefulWidget {
  const ResetOtp({
    super.key,
    required this.controller,
    required this.label,
    required this.invalid,
    required this.enabled,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String invalid;
  final bool enabled;
  final VoidCallback? onSubmitted;

  @override
  State<ResetOtp> createState() => _ResetOtpState();
}

class _ResetOtpState extends State<ResetOtp> {
  final focus = FocusNode();

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Text(widget.label, style: theme.textTheme.labelLarge),
        ),
        const SizedBox(height: 8),
        Stack(
          children: [
            TextFormField(
              controller: widget.controller,
              focusNode: focus,
              enabled: widget.enabled,
              autofillHints: const [AutofillHints.oneTimeCode],
              keyboardType: TextInputType.number,
              textInputAction: widget.onSubmitted == null
                  ? TextInputAction.next : TextInputAction.done,
              onFieldSubmitted: widget.onSubmitted == null ? null : (_) => widget.onSubmitted!(),
              autocorrect: false,
              enableSuggestions: false,
              showCursor: false,
              style: const TextStyle(color: Colors.transparent),
              decoration: InputDecoration(
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                errorBorder: InputBorder.none,
                focusedErrorBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 15),
                label: Semantics(
                  label: widget.label,
                  child: const SizedBox.shrink(),
                ),
              ),
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              validator: (value) =>
                  (value?.length ?? 0) == 6 ? null : widget.invalid,
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([widget.controller, focus]),
                    builder: (context, _) {
                      final value = widget.controller.text;
                      final selection =
                          widget.controller.selection.extentOffset;
                      final active = (selection < 0 ? value.length : selection)
                          .clamp(0, 5);
                      return Row(
                        children: [
                          for (var index = 0; index < 6; index++) ...[
                            if (index > 0) const SizedBox(width: 6),
                            Expanded(
                              child: AnimatedContainer(
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : const Duration(milliseconds: 170),
                                height: 44,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    width: focus.hasFocus && index == active
                                        ? 2
                                        : 1,
                                    color: focus.hasFocus && index == active
                                        ? const Color(0xFF8B5CF6)
                                        : colors.outlineVariant,
                                  ),
                                ),
                                child: Text(
                                  index < value.length ? value[index] : '',
                                  style: theme.textTheme.headlineSmall,
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
