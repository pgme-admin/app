// A screen that holds Back with a guard (PopScope, UnsavedChangesGuard,
// PaymentBackGuard) must route its on-screen back the same way: through
// AppBack.back / AppBack.press / Navigator.maybePop, which ask the guard.
// A direct context.pop() / Navigator.pop() skips it: that is how the
// workshop page's back left during a payment while Android's Back was held.
//
// The scan reads every back control in such a file (AppBackButton,
// HeaderBackButton, ScreenTitleBar, an AppBar `leading:`), follows its
// handler into the method it calls, and fails on a direct pop.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Files whose guard holds Back.
final _guard = RegExp(r'\b(PopScope|UnsavedChangesGuard|PaymentBackGuard)\s*\(');

/// Back controls.
final _control = RegExp(r'\b(AppBackButton|HeaderBackButton|ScreenTitleBar)\s*\(|\bleading:\s*');

/// Handler arguments of a back control.
final _handlerArg = RegExp(r'\b(onPressed|onBack|onTap)\s*:\s*');

/// A pop that does not ask the route's PopScope. (AppBack.leave is for a
/// guard that has already asked, so it skips the guard too.)
final _directPop = RegExp(
  r'\bcontext\.pop\s*\(|\bNavigator\.pop\s*\(\s*context\b|'
  r'\bNavigator\.of\(\s*context\s*\)\.pop\s*\(|'
  r'\bGoRouter\.of\(\s*context\s*\)\.pop\s*\(|\brouter\.pop\s*\(|'
  r'\bAppBack\.leave\s*\(',
);

/// Handlers allowed to pop directly, by file and method, with the reason.
const _allowed = <String, Set<String>>{
  // The payment page's X *is* its guard: it pops only after "Leave payment?"
  // was answered with Leave.
  'lib/core/widgets/gateway_widget.dart': {'_confirmLeave'},
};

int _matchClose(String s, int open, String o, String c) {
  var depth = 0;
  String? quote;
  for (var i = open; i < s.length; i++) {
    final ch = s[i];
    if (quote != null) {
      if (ch == r'\') {
        i++;
      } else if (ch == quote) {
        quote = null;
      }
      continue;
    }
    if (ch == "'" || ch == '"') {
      quote = ch;
    } else if (ch == o) {
      depth++;
    } else if (ch == c) {
      depth--;
      if (depth == 0) return i;
    }
  }
  return s.length - 1;
}

/// The expression starting at [start], up to a top-level comma or closer.
String _expression(String s, int start) {
  var depth = 0;
  String? quote;
  for (var i = start; i < s.length; i++) {
    final ch = s[i];
    if (quote != null) {
      if (ch == r'\') {
        i++;
      } else if (ch == quote) {
        quote = null;
      }
      continue;
    }
    if (ch == "'" || ch == '"') {
      quote = ch;
    } else if ('([{'.contains(ch)) {
      depth++;
    } else if (')]}'.contains(ch)) {
      if (depth == 0) return s.substring(start, i);
      depth--;
    } else if (ch == ',' && depth == 0) {
      return s.substring(start, i);
    }
  }
  return s.substring(start);
}

/// The body of method [name] in [source] ('' when not found).
String _methodBody(String source, String name) {
  final decl = RegExp(r'(?:void|Future<void>)\s+' + RegExp.escape(name) + r'\s*\([^)]*\)\s*(?:async\s*)?(=>|\{)')
      .firstMatch(source);
  if (decl == null) return '';
  if (decl.group(1) == '=>') {
    final end = source.indexOf(';', decl.end);
    return source.substring(decl.end, end < 0 ? source.length : end);
  }
  final open = decl.end - 1;
  return source.substring(open, _matchClose(source, open, '{', '}') + 1);
}

/// Back controls in [source] whose handler pops without asking the guard,
/// as "control -> handler" lines. [allowed]: methods allowed to.
List<String> directPopsInBackControls(String source,
    {Set<String> allowed = const {}}) {
  if (!_guard.hasMatch(source)) return const [];
  final found = <String>[];
  for (final c in _control.allMatches(source)) {
    final String region;
    if (c.group(1) != null) {
      final open = c.end - 1;
      region = source.substring(open, _matchClose(source, open, '(', ')') + 1);
    } else {
      region = _expression(source, c.end);
    }
    for (final h in _handlerArg.allMatches(region)) {
      final handler = _expression(region, h.end).trim();
      var code = handler;
      for (final call in RegExp(r'\b(_\w+)\b').allMatches(handler)) {
        final name = call.group(1)!;
        if (allowed.contains(name)) {
          code = '';
          break;
        }
        code += '\n${_methodBody(source, name)}';
      }
      if (_directPop.hasMatch(code)) {
        final line = '\n'.allMatches(source.substring(0, c.start)).length + 1;
        found.add('line $line: ${c.group(0)!.trim()} ${h.group(1)}: $handler');
      }
    }
  }
  return found;
}

void main() {
  test('guarded screens: every back control asks the guard', () {
    final problems = <String>[];
    var guarded = 0;
    for (final dir in ['lib/core', 'lib/features']) {
      for (final file in Directory(dir)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final path = file.path.replaceAll(r'\', '/');
        final source = file.readAsStringSync();
        if (_guard.hasMatch(source)) guarded++;
        for (final p in directPopsInBackControls(source,
            allowed: _allowed[path] ?? const {})) {
          problems.add('$path $p');
        }
      }
    }
    expect(guarded, greaterThan(10), reason: 'the scan found the guarded files');
    expect(problems, isEmpty,
        reason: 'Use AppBack.back(context) / AppBack.press(context) (or '
            'Navigator.maybePop) so the screen\'s PopScope is asked. A pop '
            'that only runs after the guard\'s own question may go in '
            '_allowed, with the reason.');
  });

  group('the scan itself', () {
    const guarded = '''
      Widget build(BuildContext context) => PopScope(canPop: !_busy, child: x);
    ''';

    test('flags the workshop bug: onBack -> _goBack -> context.pop()', () {
      const source = '''$guarded
        ScreenTitleBar(title: 'Workshop', onBack: _goBack, color: c);
        void _goBack() {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/home');
          }
        }
      ''';
      expect(directPopsInBackControls(source), hasLength(1));
    });

    test('flags inline pops on an AppBar leading', () {
      const source = '''$guarded
        AppBar(leading: IconButton(icon: x, onPressed: () => Navigator.of(context).pop()));
      ''';
      expect(directPopsInBackControls(source), hasLength(1));
    });

    test('flags a reader chip that leaves without its own steps', () {
      const source = '''$guarded
        AppBackButton(onPressed: () => AppBack.press(context, _closeReader));
        void _closeReader() {
          AppBack.leave(context);
        }
      ''';
      expect(directPopsInBackControls(source), hasLength(1));
    });

    test('passes AppBack.back, AppBack.press and the default action', () {
      const source = '''$guarded
        ScreenTitleBar(title: 'Workshop', onBack: _goBack, color: c);
        AppBackButton(color: textColor);
        AppBackButton(onPressed: () => AppBack.press(context));
        void _goBack() => AppBack.back(context);
      ''';
      expect(directPopsInBackControls(source), isEmpty);
    });

    test('ignores files without a guard', () {
      const source = '''
        AppBackButton(onPressed: () => context.pop());
      ''';
      expect(directPopsInBackControls(source), isEmpty);
    });
  });
}
