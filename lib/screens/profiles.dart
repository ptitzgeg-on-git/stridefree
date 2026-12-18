// Profile picker: who is training now.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../state.dart';
import '../sync.dart';

/// Asks for a first name; null if cancelled or left empty.
Future<String?> askProfileName(BuildContext context, {String initial = ''}) {
  var value = initial;
  return showDialog<String>(
    context: context,
    builder: (c) {
      void done() {
        final name = value.trim();
        Navigator.pop(c, name.isEmpty ? null : name);
      }

      return AlertDialog(
        title: Text(l10n.profileName),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          maxLength: 20,
          textCapitalization: TextCapitalization.words,
          onChanged: (v) => value = v,
          onFieldSubmitted: (_) => done(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(l10n.cancel),
          ),
          FilledButton(onPressed: done, child: Text(l10n.save)),
        ],
      );
    },
  );
}

class ProfilePicker extends StatelessWidget {
  const ProfilePicker({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ProfileStore>();
    final sync = context.watch<SyncStore?>();
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final p in store.all)
          ChoiceChip(
            label: Text(
              ProfileStore.nameOf(p),
              style: const TextStyle(fontSize: 16),
            ),
            selected: p == store.current,
            onSelected: (_) => store.select(p),
          ),
        for (final r in sync?.elsewhere ?? const <RemoteProfile>[])
          ActionChip(
            avatar: const Icon(Icons.cloud_download_outlined, size: 18),
            label: Text(r.name.isEmpty ? l10n.defaultProfileName : r.name),
            onPressed: () => sync!.adopt(r),
          ),
        ActionChip(
          avatar: const Icon(Icons.person_add_alt_1, size: 18),
          label: Text(l10n.add),
          onPressed: () async {
            final name = await askProfileName(context);
            if (name != null) store.add(name);
          },
        ),
      ],
    );
  }
}
