import 'package:flutter_test/flutter_test.dart';
import 'package:keytao/src/ui/mobile_keyboard_preview.dart';

const _up = {'type': 'input', 'value': 'U'};
const _down = {'type': 'input', 'value': 'D'};
const _left = {'type': 'edit', 'value': 'cursorLeft'};
const _right = {'type': 'edit', 'value': 'cursorRight'};
const _long = {'type': 'input', 'value': 'L'};
const _asciiLong = {'type': 'input', 'value': 'A'};
const _hintInput = {'type': 'input', 'value': '!'};

const _full = {
  'label': 'a',
  'swipeUp': _up,
  'swipeDown': _down,
  'swipeLeft': _left,
  'swipeRight': _right,
  'longPress': _long,
  'asciiLongPress': _asciiLong,
  'hint': '!',
};
const _bare = {
  'label': 'a',
  'longPress': _long,
  'asciiLongPress': _asciiLong,
  'hint': '!',
};
const _hintOnly = {'label': 'a', 'hint': '!'};
const _longHint = {'label': 'a', 'hint': 'ab'};
const _leftOnly = {'label': 'a', 'swipeLeft': _left};

const _tap = KeyboardPreviewGesture.tap;
const _swipeUp = KeyboardPreviewGesture.swipeUp;
const _swipeDown = KeyboardPreviewGesture.swipeDown;
const _swipeLeft = KeyboardPreviewGesture.swipeLeft;
const _swipeRight = KeyboardPreviewGesture.swipeRight;

void main() {
  // (name, key, dx, dy, english, flickKeysEnabled, gesture, command)
  final cases = <(
    String,
    Map<String, dynamic>,
    double,
    double,
    bool,
    bool,
    KeyboardPreviewGesture,
    Map<String, dynamic>?,
  )>[
    // Up.
    ('up set zh', _full, 0, -30, false, true, _swipeUp, _up),
    ('up set en', _full, 0, -30, true, true, _swipeUp, _up),
    ('up unset zh -> longPress', _bare, 0, -30, false, true, _swipeUp, _long),
    ('up unset en -> asciiLongPress', _bare, 0, -30, true, true, _swipeUp, _asciiLong),
    ('up unset -> 1-char hint', _hintOnly, 0, -30, false, true, _swipeUp, _hintInput),
    ('up unset, long hint -> tap', _longHint, 0, -30, false, true, _tap, null),
    ('up unset, nothing -> tap', {'label': 'a'}, 0, -30, true, true, _tap, null),
    // Down.
    ('down set zh', _full, 0, 30, false, true, _swipeDown, _down),
    ('down set en', _full, 0, 30, true, true, _swipeDown, _down),
    ('down set, flick off', _full, 0, 30, false, false, _swipeDown, _down),
    ('down unset zh -> longPress', _bare, 0, 30, false, true, _swipeDown, _long),
    ('down unset en -> asciiLongPress', _bare, 0, 30, true, true, _swipeDown, _asciiLong),
    ('down unset, flick off -> tap', _bare, 0, 30, true, false, _tap, null),
    ('down unset -> 1-char hint', _hintOnly, 0, 30, false, true, _swipeDown, _hintInput),
    // Left.
    ('left set zh', _full, -30, 5, false, true, _swipeLeft, _left),
    ('left set en', _full, -30, 5, true, true, _swipeLeft, _left),
    ('left unset zh -> tap', _bare, -30, 5, false, true, _tap, null),
    ('left unset en -> tap', _bare, -30, 5, true, true, _tap, null),
    ('left unset, diagonal -> vertical by dy', _bare, -40, -25, false, true, _swipeUp, _long),
    // Right.
    ('right set zh', _full, 30, -5, false, true, _swipeRight, _right),
    ('right set en', _full, 30, -5, true, true, _swipeRight, _right),
    ('right unset zh -> tap', _bare, 30, -5, false, true, _tap, null),
    ('right unset en -> tap', _bare, 30, -5, true, true, _tap, null),
    ('right unset, other side set -> nothing', _leftOnly, 30, 0, false, true, _swipeRight, null),
    // Below threshold and direction ties.
    ('below threshold zh', _full, 10, -10, false, true, _tap, null),
    ('below threshold en', _full, -17, 17, true, true, _tap, null),
    ('|dx| == |dy| is vertical', _full, 25, -25, false, true, _swipeUp, _up),
    ('horizontal key, mostly vertical', _full, 10, -30, true, true, _swipeUp, _up),
    ('dx at threshold', _full, 18, 0, false, true, _swipeRight, _right),
    ('dy at threshold', _full, 0, -18, false, true, _swipeUp, _up),
  ];

  for (final (name, key, dx, dy, english, flick, gesture, command) in cases) {
    test(name, () {
      final result = resolveKeyDrag(
        key,
        dx,
        dy,
        ascii: english,
        flickKeysEnabled: flick,
        threshold: 18,
      );
      expect(result.gesture, gesture);
      expect(result.command, command);
    });
  }
}
