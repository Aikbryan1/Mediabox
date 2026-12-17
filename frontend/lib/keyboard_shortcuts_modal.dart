import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'theme.dart';

/// Keyboard Shortcuts Modal
/// Shows on first app launch with "Don't show again" checkbox
/// Triggered by ? help button
class KeyboardShortcutsModal extends StatefulWidget {
  final VoidCallback onDismissed;
  final bool showOnFirstLaunch;

  const KeyboardShortcutsModal({
    super.key,
    required this.onDismissed,
    this.showOnFirstLaunch = false,
  });

  @override
  State<KeyboardShortcutsModal> createState() => _KeyboardShortcutsModalState();
}

class _KeyboardShortcutsModalState extends State<KeyboardShortcutsModal> {
  bool _dontShowAgain = false;

  @override
  void initState() {
    super.initState();
    // Load preference
    if (widget.showOnFirstLaunch) {
      _dontShowAgain = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: mbP.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 700),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Row(
                children: [
                  Icon(LucideIcons.keyboard, size: 20, color: mbP.primary),
                  const SizedBox(width: 12),
                  Text(
                    'Keyboard Shortcuts',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: mbP.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(LucideIcons.x, size: 18),
                    color: mbP.textSecondary,
                    onPressed: () => widget.onDismissed(),
                  ),
                ],
              ),
            ),

            const Divider(height: 1),

            // Content
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ShortcutSection(
                      title: 'Navigation',
                      shortcuts: const [
                        ShortcutItem(key: '/', description: 'Focus search bar'),
                        ShortcutItem(
                          key: '1-9',
                          description: 'Switch to tab 1-9',
                        ),
                        ShortcutItem(
                          key: 'Esc',
                          description: 'Dismiss overlay / Go back',
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _ShortcutSection(
                      title: 'Media Playback',
                      shortcuts: const [
                        ShortcutItem(key: 'Space', description: 'Play / Pause'),
                        ShortcutItem(
                          key: '← / →',
                          description: 'Seek ±10 seconds',
                        ),
                        ShortcutItem(
                          key: 'Shift+P',
                          description: 'Previous Episode',
                        ),
                        ShortcutItem(
                          key: 'Shift+N',
                          description: 'Next Episode',
                        ),
                        ShortcutItem(key: 'M', description: 'Toggle mute'),
                        ShortcutItem(
                          key: 'F',
                          description: 'Toggle fullscreen',
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _ShortcutSection(
                      title: 'Quick Actions',
                      shortcuts: const [
                        ShortcutItem(key: 'S', description: 'Toggle watchlist'),
                        ShortcutItem(
                          key: 'W',
                          description: 'Toggle watched status',
                        ),
                        ShortcutItem(key: 'L', description: 'Like / Unlike'),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Footer with checkbox
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Row(
                children: [
                  if (widget.showOnFirstLaunch) ...[
                    Checkbox(
                      value: _dontShowAgain,
                      onChanged: (value) =>
                          setState(() => _dontShowAgain = value ?? false),
                      activeColor: mbP.primary,
                      side: BorderSide(color: mbP.border),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      "Don't show again",
                      style: TextStyle(fontSize: 13, color: mbP.textSecondary),
                    ),
                    const SizedBox(width: 16),
                  ],
                  const Spacer(),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: mbP.primary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
                    ),
                    onPressed: () => widget.onDismissed(),
                    child: Text(
                      'Got it',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Player Shortcuts Overlay (shows inside video player)
class PlayerShortcutsOverlay extends StatelessWidget {
  final VoidCallback onDismissed;

  const PlayerShortcutsOverlay({super.key, required this.onDismissed});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onDismissed,
      child: Container(
        color: Colors.black.withValues(alpha: 0.8),
        child: Center(
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: mbP.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(LucideIcons.keyboard, size: 20, color: mbP.primary),
                    const SizedBox(width: 12),
                    Text(
                      'Player Shortcuts',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: mbP.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: Icon(LucideIcons.x, size: 18),
                      color: mbP.textSecondary,
                      onPressed: onDismissed,
                    ),
                  ],
                ),
                const Divider(height: 1),
                const SizedBox(height: 12),
                const _ShortcutSection(
                  title: 'Playback',
                  shortcuts: [
                    ShortcutItem(key: 'Space', description: 'Play / Pause'),
                    ShortcutItem(key: '← / →', description: 'Seek ±10 seconds'),
                    ShortcutItem(
                      key: 'Shift+P',
                      description: 'Previous Episode',
                    ),
                    ShortcutItem(key: 'Shift+N', description: 'Next Episode'),
                    ShortcutItem(key: 'M', description: 'Toggle mute'),
                    ShortcutItem(key: 'F', description: 'Toggle fullscreen'),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ShortcutItem {
  final String key;
  final String description;

  const ShortcutItem({required this.key, required this.description});
}

class _ShortcutSection extends StatelessWidget {
  final String title;
  final List<ShortcutItem> shortcuts;

  const _ShortcutSection({required this.title, required this.shortcuts});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: mbP.textSecondary,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 8),
        ...shortcuts.map(
          (shortcut) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: mbP.card,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: mbP.border),
                  ),
                  child: Text(
                    shortcut.key,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: mbP.primary,
                      fontFamily: 'Consolas',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    shortcut.description,
                    style: TextStyle(fontSize: 13, color: mbP.textPrimary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
