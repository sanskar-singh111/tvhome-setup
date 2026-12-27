// "Your TVs": the TVs that finished setup on this device, last used first. Choosing one opens the editor on it. Shown
// when the app opens and there are several, and from the editor's Your TVs. Forget takes one off the list.
import 'package:flutter/widgets.dart';

import '../../core/saved_tvs.dart';
import '../../editor/privacy.dart';
import '../../editor/update_ui.dart';
import '../../ui/buttons.dart';
import '../../ui/dialog.dart';
import '../../ui/form_factor.dart';
import '../../ui/icons.dart';
import '../../ui/tokens.dart';
import '../setup_controller.dart';
import '../step_card.dart';

class YourTvs extends StatelessWidget {
  const YourTvs({super.key, required this.c});
  final SetupController c;

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "used today", "used yesterday", "used on 3 Dec".
  static String used(DateTime at, DateTime now) {
    final a = at.toLocal(), day = DateTime(a.year, a.month, a.day);
    if (!day.isBefore(DateTime(now.year, now.month, now.day))) return 'used today';
    if (!day.isBefore(DateTime(now.year, now.month, now.day - 1))) return 'used yesterday';
    return 'used on ${a.day} ${_months[a.month - 1]}${a.year == now.year ? '' : ' ${a.year}'}';
  }

  @override
  Widget build(BuildContext context) => StepCard(
    title: 'Your TVs',
    lead: 'Choose the one to change. The one you used last comes first.',
    actions: ButtonRow(
      children: [AppButton.secondary(label: 'Set up another TV', icon: AppIcons.plus, onPressed: c.leavePicker)],
    ),
    children: [
      for (final t in c.saved.all) _row(context, t),
      const SizedBox(height: Space.s),
      Wrap(
        spacing: Space.l,
        children: [
          TextLink(label: 'Look around without a TV', onPressed: c.openDemo),
          TextLink(label: 'Check for updates', onPressed: () => showUpdateCheck(context, c.env)),
          TextLink(label: 'Privacy', onPressed: () => showPrivacy(context)),
        ],
      ),
    ],
  );

  Widget _row(BuildContext context, SavedTv t) {
    final when = used(t.lastUsed, c.env.fixedTime ?? DateTime.now());
    final detail = t.name == t.model ? '${when[0].toUpperCase()}${when.substring(1)}' : '${t.model}, $when';
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Row(
        children: [
          Expanded(
            child: ChoiceCard(
              onTap: () => c.openSaved(t),
              semanticLabel: '${t.name}, $detail',
              padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: 14),
              child: Row(
                children: [
                  const Icon(AppIcons.tv, color: Palette.white, size: 22),
                  const SizedBox(width: Space.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.name, style: Type.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 2),
                        Text(detail, style: Type.bodySmall),
                      ],
                    ),
                  ),
                  const Icon(AppIcons.arrowRight, color: Palette.white, size: 20),
                ],
              ),
            ),
          ),
          const SizedBox(width: Space.s),
          AppButton.secondary(
            label: FormFactor.of(context).isPhone ? 'Forget ${t.name}' : 'Forget',
            icon: FormFactor.of(context).isPhone ? AppIcons.close : null,
            iconOnly: FormFactor.of(context).isPhone,
            onPressed: () => askToForget(context, c, t),
          ),
        ],
      ),
    );
  }
}

/// "Forget this TV?", then forgets it.
Future<void> askToForget(BuildContext context, SetupController c, SavedTv t) async {
  final yes = await showGlassDialog<bool>(
    context,
    builder: (context) => GlassDialog(
      title: 'Forget ${t.name}?',
      body: const Text(
        'What this app keeps about it here goes: its name, address and theme pictures. Nothing on the TV changes, and '
        'the copy for Undo everything stays. To change this TV again, set it up again.',
      ),
      actions: [
        AppButton.secondary(label: 'Cancel', autofocus: true, onPressed: () => Navigator.of(context).pop(false)),
        AppButton(label: 'Forget this TV', onPressed: () => Navigator.of(context).pop(true)),
      ],
    ),
  );
  if (yes ?? false) c.forget(t);
}
