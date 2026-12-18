import 'package:flutter/material.dart';

/// Аватар з літерою та зеленою/сірою цяткою online/offline.
class PresenceAvatar extends StatelessWidget {
  const PresenceAvatar({super.key, required this.name, required this.online});

  final String name;
  final bool online;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(child: Text(name.isEmpty ? '?' : name[0].toUpperCase())),
        Positioned(
          right: -1,
          bottom: -1,
          child: Container(
            width: 13,
            height: 13,
            decoration: BoxDecoration(
              color: online ? Colors.green : Colors.grey,
              shape: BoxShape.circle,
              border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2),
            ),
          ),
        ),
      ],
    );
  }
}
