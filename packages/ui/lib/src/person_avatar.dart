import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// The photo of an actor or a director, or an icon without one.
class PersonAvatar extends StatelessWidget {
  const PersonAvatar(this.photoUrl, {super.key, this.radius});

  final String? photoUrl;
  final double? radius;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: BtfColors.dusk,
    foregroundImage: photoUrl == null ? null : NetworkImage(photoUrl!),
    child: const Icon(Icons.person, color: BtfColors.blush),
  );
}
