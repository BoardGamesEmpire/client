import 'dart:async';
import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

void main() {
  group('rowsAround (#1170)', () {
    test('gives the row, those after it, then those before it', () {
      expect(rowsAround(['a', 'b', 'c', 'd'], 'b'), ['b', 'c', 'd', 'a']);
    });

    test('puts those before it nearest first', () {
      expect(rowsAround(['a', 'b', 'c', 'd'], 'd'), ['d', 'c', 'b', 'a']);
    });

    test('gives a row that is not listed alone', () {
      expect(rowsAround(['a', 'b'], 'z'), ['z']);
      expect(rowsAround(const <String>[], 'z'), ['z']);
    });
  });

  group('BgeOpenedRowWatch (#1170)', () {
    for (final opener in _Opener.values) {
      group('from a row opened by ${opener.title}', () {
        /// Opens row b, with the control the framework goes back to once b
        /// has gone not the row that follows it.
        Future<_ListPageState> open(
          WidgetTester tester, {
          _Over over = _Over.page,
          TargetPlatform? platform,
          Widget? home,
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(platform: platform),
              home: home ?? _ListPage(over: over),
            ),
          );
          final page = tester.state<_ListPageState>(find.byType(_ListPage));
          await _tab(tester);
          if (_focused == 'Rail') await _tab(tester);
          _expectFocusOn('Before');
          switch (opener) {
            case _Opener.keyboard:
              await _tab(tester);
              await _tab(tester);
              _expectFocusOn('Row b');
              await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            case _Opener.semantics:
              final row = tester.getSemantics(find.text('Row b'));
              row.owner!.performAction(row.id, SemanticsAction.tap);
          }
          await tester.pumpAndSettle();
          expect(find.text('Opened b'), findsOneWidget);
          return page;
        }

        /// Where the framework gives focus back to with every row listed.
        final handedBack = opener == _Opener.keyboard ? 'Row b' : 'Before';

        /// And with b gone: the page's focus before it.
        final handedBackWithoutB = opener == _Opener.keyboard
            ? 'Row a'
            : 'Before';

        /// Moves focus off the control the framework chose, and back. Not by
        /// way of row c: with b gone, the framework goes back the way the
        /// user came, and c is where the watch would put focus.
        Future<void> moveAwayAndBack(WidgetTester tester) async {
          Future<void> tab() async {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }

          final from = _focused;
          if (from == 'Row b') {
            await _shiftTab(tester);
            expect(_focused, isNot(from));
            await tab();
          } else {
            await tab();
            expect(_focused, isNot(from));
            await _shiftTab(tester);
          }
          expect(_focused, from);
        }

        testWidgets('a row gone while covered: on return focus goes to the '
            'next row', (tester) async {
          final page = await open(tester);

          page.show(['a', 'c', 'd']);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pump();
          _expectFocusOn(handedBackWithoutB);
          await tester.pumpAndSettle();

          _expectFocusOn('Row c');
          expect(page.watch.opened, isNull);
        });

        testWidgets('a row gone while the route above is still going: focus '
            'goes on once it has', (tester) async {
          final page = await open(tester);

          _pop(tester);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          page.show(['a', 'c', 'd']);
          await tester.pump();
          await tester.pump();
          expect(find.text('Opened b'), findsOneWidget);
          _expectFocusOn(handedBackWithoutB);
          await tester.pumpAndSettle();

          _expectFocusOn('Row c');
        });

        testWidgets('a row gone in the frame the route above finishes '
            'leaving: focus goes to the next row', (tester) async {
          final page = await open(tester);
          final above = ModalRoute.of(page.context)!.secondaryAnimation!;
          final exit = ModalRoute.of(
            tester.element(find.text('Opened b')),
          )!.reverseTransitionDuration;

          _pop(tester);
          await tester.pump();
          await tester.pump(exit);
          expect(above.status, AnimationStatus.reverse);
          page.show(['a', 'c', 'd']);
          await tester.pump(const Duration(milliseconds: 1));
          expect(above.status, AnimationStatus.dismissed);
          await tester.pumpAndSettle();

          _expectFocusOn('Row c');
        });

        testWidgets('a row gone after the return: focus goes on then', (
          tester,
        ) async {
          final page = await open(tester);

          _pop(tester);
          await tester.pumpAndSettle();
          _expectFocusOn(handedBack);
          expect(page.watch.opened, 'b');
          page.show(['a', 'c', 'd']);
          await tester.pumpAndSettle();

          _expectFocusOn('Row c');
          expect(page.watch.opened, isNull);
        });

        testWidgets("a row still listed: focus is the framework's", (
          tester,
        ) async {
          final page = await open(tester);

          // Another row goes, and takes no focus with it.
          page.show(['a', 'b', 'd']);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pumpAndSettle();

          _expectFocusOn(handedBack);
        });

        testWidgets('focus the user moves on the way back ends the watch', (
          tester,
        ) async {
          final page = await open(tester);

          page.show(['a', 'c', 'd']);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          _expectFocusOn(handedBackWithoutB);
          // To the control after the one the framework chose, and past c,
          // where the watch would put it.
          final stops = opener == _Opener.keyboard ? 2 : 3;
          for (var i = 0; i < stops; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          expect(find.text('Opened b'), findsOneWidget);
          expect(page.watch.opened, isNull);
          await tester.pumpAndSettle();

          _expectFocusOn('Row d');
        });

        testWidgets('focus the user moves away and back onto the node the '
            'framework chose stays there when the row goes', (tester) async {
          final page = await open(tester);

          page.show(['a', 'c', 'd']);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          _expectFocusOn(handedBackWithoutB);
          await moveAwayAndBack(tester);
          expect(find.text('Opened b'), findsOneWidget);
          await tester.pumpAndSettle();

          _expectFocusOn(handedBackWithoutB);
        });

        testWidgets('under a dialog, which runs no secondary animation, the '
            'hand-off still settles', (tester) async {
          final page = await open(tester, over: _Over.dialog);
          expect(
            ModalRoute.of(page.context)!.secondaryAnimation!.status,
            AnimationStatus.dismissed,
          );

          page.show(['a', 'c', 'd']);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pumpAndSettle();

          _expectFocusOn('Row c');
        });

        testWidgets('under a dialog, focus the user moves away and back after '
            'the return stays there when the row goes', (tester) async {
          final page = await open(tester, over: _Over.dialog);

          _pop(tester);
          await tester.pumpAndSettle();
          _expectFocusOn(handedBack);
          expect(page.watch.opened, 'b');
          await moveAwayAndBack(tester);
          expect(page.watch.opened, isNull);
          page.show(['a', 'c', 'd']);
          await tester.pumpAndSettle();

          _expectFocusOn(handedBackWithoutB);
        });

        testWidgets('a back gesture let go of keeps the watch', (tester) async {
          final page = await open(tester, platform: TargetPlatform.iOS);

          final gesture = await tester.startGesture(const Offset(5, 300));
          await gesture.moveBy(const Offset(60, 0));
          await tester.pump();
          await gesture.moveBy(const Offset(60, 0));
          await tester.pump();
          expect(
            ModalRoute.of(page.context)!.secondaryAnimation!.value,
            lessThan(1),
          );
          await gesture.up();
          await tester.pumpAndSettle();
          expect(find.text('Opened b'), findsOneWidget);
          expect(page.watch.opened, 'b');

          page.show(['a', 'c', 'd']);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pumpAndSettle();

          _expectFocusOn('Row c');
        });

        testWidgets('another route opened after the return ends the watch', (
          tester,
        ) async {
          final page = await open(tester);

          _pop(tester);
          await tester.pumpAndSettle();
          page.openOther();
          await tester.pumpAndSettle();
          expect(page.watch.opened, isNull);

          page.show(['a', 'c', 'd']);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pumpAndSettle();

          _expectFocusOn(handedBackWithoutB);
        });

        testWidgets('while the list is unknown it waits, and settles on the '
            'next answer', (tester) async {
          final page = await open(tester);

          _pop(tester);
          await tester.pumpAndSettle();
          page.read();
          await tester.pumpAndSettle();
          expect(page.watch.opened, 'b');
          page.show(['a', 'c', 'd']);
          await tester.pumpAndSettle();

          _expectFocusOn('Row c');
          expect(page.watch.opened, isNull);
        });

        testWidgets('a change the user made to the list ends the watch', (
          tester,
        ) async {
          final page = await open(tester);

          _pop(tester);
          await tester.pumpAndSettle();
          page.show(['a', 'c', 'd'], byUser: true);
          expect(page.watch.opened, isNull);
          await tester.pumpAndSettle();

          _expectFocusOn(handedBackWithoutB);
        });

        testWidgets('a change the user made under the route is one like any '
            'other', (tester) async {
          final page = await open(tester);

          page.show(['a', 'c', 'd'], byUser: true);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pumpAndSettle();

          _expectFocusOn('Row c');
        });

        testWidgets('a row that goes and is listed again by the return: focus '
            'is on ${opener == _Opener.keyboard ? 'it' : 'the control the '
                      'framework chose'}', (tester) async {
          final page = await open(tester);

          page.show(['a', 'c', 'd']);
          await tester.pumpAndSettle();
          page.show(['a', 'b', 'c', 'd']);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pumpAndSettle();

          _expectFocusOn(handedBack);
          expect(page.watch.opened, isNull);
        });

        testWidgets('told of no list before it, a row gone and listed again '
            'is waited on, and goes on from itself alone', (tester) async {
          final page = await open(tester);

          page.showPlainly(['a', 'c', 'd']);
          await tester.pumpAndSettle();
          page.showPlainly(['a', 'b', 'c', 'd']);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pumpAndSettle();
          expect(page.watch.opened, 'b');
          // And after the return, before the frame.
          page
            ..showPlainly(['a', 'c', 'd'])
            ..showPlainly(['a', 'b', 'c', 'd']);
          await tester.pumpAndSettle();
          expect(page.watch.opened, 'b');
          expect(page.tried, isNull);

          page.showPlainly(['a', 'c', 'd']);
          await tester.pump();
          expect(page.tried, ['b']);
          expect(page.watch.opened, isNull);
        });

        testWidgets('told of an empty list before it, a row gone and listed '
            'again ends the watch', (tester) async {
          final page = await open(tester);

          page.showPlainly(['a', 'c', 'd'], before: const []);
          await tester.pumpAndSettle();
          page.showPlainly(['a', 'b', 'c', 'd'], before: const []);
          await tester.pumpAndSettle();
          _pop(tester);
          await tester.pumpAndSettle();

          expect(page.watch.opened, isNull);
        });

        testWidgets('a page that goes first ends the watch, and the frame it '
            'asked for settles nothing', (tester) async {
          final page = await open(tester);

          _pop(tester);
          await tester.pumpAndSettle();
          expect(page.watch.opened, 'b');
          page.show(['a', 'c', 'd']);
          await tester.pumpWidget(
            const MaterialApp(home: Text('Elsewhere'), key: ValueKey(2)),
          );

          expect(page.openedOnceDisposed, isEmpty);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        });

        for (final instant in [false, true]) {
          group(
            'that leaves as the pages change${instant ? ', with a '
                      'transition of no length' : ''}',
            () {
              Future<(_ListPageState, _PagesHostState)> openPage(
                WidgetTester tester, {
                bool rail = false,
              }) async {
                final page = await open(
                  tester,
                  home: _PagesHost(instant: instant, rail: rail),
                );
                return (
                  page,
                  tester.state<_PagesHostState>(find.byType(_PagesHost)),
                );
              }

              testWidgets('a row gone while covered: focus goes to the next '
                  'row', (tester) async {
                final (page, pages) = await openPage(tester);

                page.show(['a', 'c', 'd']);
                await tester.pumpAndSettle();
                pages.leave();
                await tester.pumpAndSettle();

                expect(find.text('Opened b'), findsNothing);
                _expectFocusOn('Row c');
                expect(page.watch.opened, isNull);
              });

              testWidgets('a row gone in the frame the page leaves in: focus '
                  'goes to the next row', (tester) async {
                final (page, pages) = await openPage(tester);

                pages.leave();
                page.show(['a', 'c', 'd']);
                await tester.pumpAndSettle();

                _expectFocusOn('Row c');
              });

              testWidgets('a row gone after the return: focus goes on then', (
                tester,
              ) async {
                final (page, pages) = await openPage(tester);

                pages.leave();
                await tester.pumpAndSettle();
                _expectFocusOn(handedBack);
                expect(page.watch.opened, 'b');
                page.show(['a', 'c', 'd']);
                await tester.pumpAndSettle();

                _expectFocusOn('Row c');
              });

              testWidgets('focus the user moves after the return, and back, '
                  'stays there when the row goes', (tester) async {
                final (page, pages) = await openPage(tester);

                pages.leave();
                await tester.pumpAndSettle();
                _expectFocusOn(handedBack);
                await moveAwayAndBack(tester);
                expect(page.watch.opened, isNull);
                page.show(['a', 'c', 'd']);
                await tester.pumpAndSettle();

                _expectFocusOn(handedBackWithoutB);
              });

              if (!instant) {
                testWidgets(
                  'focus the user moves on the way back stays there',
                  (
                    tester,
                  ) async {
                    final (page, pages) = await openPage(tester);

                    page.show(['a', 'c', 'd']);
                    await tester.pumpAndSettle();
                    pages.leave();
                    await tester.pump();
                    await tester.pump(const Duration(milliseconds: 50));
                    _expectFocusOn(handedBackWithoutB);
                    await moveAwayAndBack(tester);
                    expect(find.text('Opened b'), findsOneWidget);
                    expect(page.watch.opened, isNull);
                    await tester.pumpAndSettle();

                    _expectFocusOn(handedBackWithoutB);
                  },
                );
              }

              testWidgets('focus on a control beside the list stays there when '
                  'the row has gone', (tester) async {
                final (page, pages) = await openPage(tester, rail: true);
                await _tabTo(tester, 'Rail');
                _expectFocusOn('Rail');

                page.show(['a', 'c', 'd']);
                await tester.pumpAndSettle();
                pages.leave();
                await tester.pumpAndSettle();

                _expectFocusOn('Rail');
                expect(page.watch.opened, isNull);
              });

              testWidgets('focus on a control beside the list stays there when '
                  'the row goes after the return', (tester) async {
                final (page, pages) = await openPage(tester, rail: true);
                await _tabTo(tester, 'Rail');
                _expectFocusOn('Rail');

                pages.leave();
                await tester.pumpAndSettle();
                _expectFocusOn('Rail');
                page.show(['a', 'c', 'd']);
                await tester.pumpAndSettle();

                _expectFocusOn('Rail');
              });

              testWidgets('focus the user moves in from a control beside the '
                  'list stays there when the row goes', (tester) async {
                final (page, pages) = await openPage(tester, rail: true);
                await _tabTo(tester, 'Rail');
                _expectFocusOn('Rail');

                pages.leave();
                await tester.pumpAndSettle();
                await _tab(tester);
                _expectFocusOn(handedBack);
                expect(page.watch.opened, isNull);
                page.show(['a', 'c', 'd']);
                await tester.pumpAndSettle();

                _expectFocusOn(handedBackWithoutB);
              });
            },
          );
        }

        group('with the app suspended and resumed', () {
          // The focus manager follows the app's state on these only.
          const desktop = TargetPlatformVariant({TargetPlatform.macOS});

          void suspend(WidgetTester tester) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            expect(
              FocusManager.instance.primaryFocus,
              same(FocusManager.instance.rootScope),
            );
          }

          void resume(WidgetTester tester) => tester.binding
              .handleAppLifecycleStateChanged(AppLifecycleState.resumed);

          testWidgets('after the return, a row gone later hands focus on', (
            tester,
          ) async {
            final page = await open(tester);
            _pop(tester);
            await tester.pumpAndSettle();

            suspend(tester);
            await tester.pumpAndSettle();
            resume(tester);
            await tester.pumpAndSettle();
            _expectFocusOn(handedBack);
            expect(page.watch.opened, 'b');
            page.show(['a', 'c', 'd']);
            await tester.pumpAndSettle();

            _expectFocusOn('Row c');
          }, variant: desktop);

          testWidgets('a row gone meanwhile hands focus on', (tester) async {
            final page = await open(tester);
            _pop(tester);
            await tester.pumpAndSettle();

            suspend(tester);
            page.show(['a', 'c', 'd']);
            await tester.pumpAndSettle();
            resume(tester);
            await tester.pumpAndSettle();

            _expectFocusOn('Row c');
          }, variant: desktop);

          testWidgets('a row gone meanwhile leaves focus on a control beside '
              'the list', (tester) async {
            final page = await open(
              tester,
              home: const _PagesHost(instant: false, rail: true),
            );
            await _tabTo(tester, 'Rail');
            tester.state<_PagesHostState>(find.byType(_PagesHost)).leave();
            await tester.pumpAndSettle();

            suspend(tester);
            page.show(['a', 'c', 'd']);
            await tester.pumpAndSettle();
            resume(tester);
            await tester.pumpAndSettle();

            _expectFocusOn('Rail');
          }, variant: desktop);

          testWidgets('focus the user moves from nothing, the page having come '
              'back meanwhile, stays there when the row goes', (tester) async {
            final page = await open(tester);

            suspend(tester);
            _pop(tester);
            await tester.pumpAndSettle();
            resume(tester);
            await tester.pumpAndSettle();
            // The control that had focus went with the page above.
            expect(
              FocusManager.instance.primaryFocus,
              same(FocusManager.instance.rootScope),
            );
            expect(page.watch.opened, 'b');
            // As a press on a field does. Tab moves nothing from here, as no
            // control hears the key.
            page.controls['d']!.requestFocus();
            await tester.pumpAndSettle();
            _expectFocusOn('Row d');
            expect(page.watch.opened, isNull);
            page.show(['a', 'c', 'd']);
            await tester.pumpAndSettle();

            _expectFocusOn('Row d');
          }, variant: desktop);

          testWidgets('a row gone with no move since the page came back '
              'meanwhile hands focus on', (tester) async {
            final page = await open(tester);

            suspend(tester);
            _pop(tester);
            await tester.pumpAndSettle();
            resume(tester);
            await tester.pumpAndSettle();
            page.show(['a', 'c', 'd']);
            await tester.pumpAndSettle();

            _expectFocusOn('Row c');
          }, variant: desktop);

          testWidgets('focus the framework gives back to the page, which came '
              'back meanwhile, does not end the watch', (tester) async {
            final page = await open(tester);

            suspend(tester);
            _pop(tester);
            await tester.pumpAndSettle();
            resume(tester);
            _focusView(tester);
            await tester.pumpAndSettle();
            _expectFocusOn(handedBack);
            expect(page.watch.opened, 'b');
            page.show(['a', 'c', 'd']);
            await tester.pumpAndSettle();

            _expectFocusOn('Row c');
          }, variant: desktop);

          testWidgets('focus the user moves once it is back ends the watch', (
            tester,
          ) async {
            final page = await open(tester);
            _pop(tester);
            await tester.pumpAndSettle();

            suspend(tester);
            await tester.pumpAndSettle();
            resume(tester);
            await tester.pumpAndSettle();
            await moveAwayAndBack(tester);
            expect(page.watch.opened, isNull);
            page.show(['a', 'c', 'd']);
            await tester.pumpAndSettle();

            _expectFocusOn(handedBackWithoutB);
          }, variant: desktop);
        });
      });
    }

    testWidgets('focus the user moves from nothing, the control it came back '
        'to having gone while the app was suspended, stays there when the row '
        'goes', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: _ListPage()));
      final page = tester.state<_ListPageState>(find.byType(_ListPage));
      await _tabTo(tester, 'Row a');
      final row = tester.getSemantics(find.text('Row b'));
      row.owner!.performAction(row.id, SemanticsAction.tap);
      await tester.pumpAndSettle();
      _pop(tester);
      await tester.pumpAndSettle();
      _expectFocusOn('Row a');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      page.show(['b', 'c', 'd']);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus,
        same(FocusManager.instance.rootScope),
      );
      expect(page.watch.opened, 'b');
      // As a press on a field does. Tab moves nothing from here, as no
      // control hears the key.
      page.controls['d']!.requestFocus();
      await tester.pumpAndSettle();
      _expectFocusOn('Row d');
      expect(page.watch.opened, isNull);
      page.show(['c', 'd']);
      await tester.pumpAndSettle();

      _expectFocusOn('Row d');
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

    testWidgets('asks for the frame it settles after', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: _ListPage()));
      final page = tester.state<_ListPageState>(find.byType(_ListPage));
      await _tab(tester);
      await _tab(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      _pop(tester);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      page.watch.listChanged(before: const ['a']);

      expect(tester.binding.hasScheduledFrame, isTrue);
    });

    group('a route no row opened', () {
      for (final adopts in [true, false]) {
        testWidgets(
          adopts
              ? 'with a focused row named, has that row watched'
              : 'with none named, leaves focus to the framework',
          (tester) async {
            await tester.pumpWidget(
              MaterialApp(home: _ListPage(adopts: adopts)),
            );
            final page = tester.state<_ListPageState>(find.byType(_ListPage));
            await _tab(tester);
            await _tab(tester);
            await _tab(tester);
            _expectFocusOn('Row b');

            page.openOther();
            await tester.pumpAndSettle();
            expect(page.watch.opened, adopts ? 'b' : isNull);
            page.show(['a', 'c', 'd']);
            await tester.pumpAndSettle();
            _pop(tester);
            await tester.pumpAndSettle();

            _expectFocusOn(adopts ? 'Row c' : 'Row a');
          },
        );
      }
    });
  });
}

enum _Opener {
  keyboard('the keyboard'),
  semantics('a screen reader');

  const _Opener(this.title);

  final String title;
}

/// What a row opens.
enum _Over { page, dialog, pages }

Future<void> _tab(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pumpAndSettle();
}

/// Gives the app's view focus, as the platform does on a return to it: focus
/// goes to the control it had.
void _focusView(WidgetTester tester) => tester.binding.handleViewFocusChanged(
  ViewFocusEvent(
    viewId: tester.view.viewId,
    state: ViewFocusState.focused,
    direction: ViewFocusDirection.undefined,
  ),
);

/// Tabs until focus is on the control named [label].
Future<void> _tabTo(WidgetTester tester, String label) async {
  for (var i = 0; i < 6 && _focused != label; i++) {
    await _tab(tester);
  }
}

Future<void> _shiftTab(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pump();
}

void _pop(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator)).pop();

String? get _focused => FocusManager.instance.primaryFocus?.debugLabel;

void _expectFocusOn(String label) => expect(_focused, label);

/// The list in a navigator whose pages its host names, as a router's does: a
/// page leaves as the host builds without it, not by a pop.
class _PagesHost extends StatefulWidget {
  const _PagesHost({required this.instant, required this.rail});

  /// Whether pages come and go without a transition, as under reduced motion.
  final bool instant;

  /// Whether a control stands beside the navigator, as the app's rail does.
  final bool rail;

  @override
  State<_PagesHost> createState() => _PagesHostState();
}

class _PagesHostState extends State<_PagesHost> {
  final FocusNode _rail = FocusNode(debugLabel: 'Rail');

  String? _opened;

  void open(String id) => setState(() => _opened = id);

  void leave() => setState(() => _opened = null);

  Page<void> _page(String name, Widget child) => widget.instant
      ? _InstantPage(key: ValueKey(name), child: child)
      : MaterialPage(key: ValueKey(name), child: child);

  @override
  void dispose() {
    _rail.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (widget.rail)
        TextButton(
          focusNode: _rail,
          onPressed: () {},
          child: const Text('Rail'),
        ),
      Expanded(
        child: Navigator(
          onDidRemovePage: (_) {},
          pages: [
            _page('list', const _ListPage(over: _Over.pages)),
            if (_opened case final id?)
              _page(
                'opened',
                Scaffold(
                  body: TextButton(
                    onPressed: () {},
                    child: Text('Opened $id'),
                  ),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

class _InstantPage extends Page<void> {
  const _InstantPage({required this.child, super.key});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, _, _) => child,
  );
}

/// A control, then a list of rows that each open a route over it.
class _ListPage extends StatefulWidget {
  const _ListPage({this.over = _Over.page, this.adopts = false});

  final _Over over;

  /// Whether the watch is told which row has the page's focus.
  final bool adopts;

  @override
  State<_ListPage> createState() => _ListPageState();
}

class _ListPageState extends State<_ListPage> {
  final FocusNode _before = FocusNode(debugLabel: 'Before');

  final Map<String, FocusNode> controls = {
    for (final id in ['a', 'b', 'c', 'd']) id: FocusNode(debugLabel: 'Row $id'),
  };

  List<String> _ids = ['a', 'b', 'c', 'd'];

  bool _reading = false;

  /// The row still watched once the page had disposed of its watch, if any.
  /// Null until then.
  List<String>? openedOnceDisposed;

  /// The rows the watch last asked for a target among.
  List<String>? tried;

  late final BgeOpenedRowWatch<String> watch = BgeOpenedRowWatch(
    page: this,
    standingOf: (id) => _reading
        ? BgeRowStanding.unknown
        : _ids.contains(id)
        ? BgeRowStanding.listed
        : BgeRowStanding.gone,
    target: (candidates) {
      tried = candidates;
      return candidates
          .map((id) => controls[id]!)
          .where((node) => node.parent != null)
          .firstOrNull;
    },
    focusedRow: widget.adopts
        ? () {
            final focused = FocusScope.of(
              context,
              createDependency: false,
            ).focusedChild;
            return controls.entries
                .where((entry) => identical(entry.value, focused))
                .firstOrNull
                ?.key;
          }
        : null,
  );

  void show(List<String> ids, {bool byUser = false}) {
    final before = _ids;
    setState(() {
      _ids = ids;
      _reading = false;
    });
    watch.listChanged(before: before, byUser: byUser);
  }

  /// Shows [ids], and tells the watch only that the list has changed, or that
  /// it changed from [before].
  void showPlainly(List<String> ids, {List<String>? before}) {
    setState(() => _ids = ids);
    watch.listChanged(before: before);
  }

  /// Starts a read that keeps the rows on the page.
  void read() {
    setState(() => _reading = true);
    watch.listChanged(before: _ids);
  }

  void _open(String id) {
    watch.open(id, focused: controls[id]!.hasFocus);
    switch (widget.over) {
      case _Over.page:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(body: Text('Opened $id')),
          ),
        );
      case _Over.dialog:
        unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => AlertDialog(title: Text('Opened $id')),
          ),
        );
      case _Over.pages:
        context.findAncestorStateOfType<_PagesHostState>()!.open(id);
    }
  }

  void openOther() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('Other')),
    ),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    watch.didChangeDependencies();
  }

  @override
  void dispose() {
    watch.dispose();
    openedOnceDisposed = [?watch.opened];
    _before.dispose();
    for (final node in controls.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        TextButton(
          focusNode: _before,
          onPressed: () {},
          child: const Text('Before'),
        ),
        for (final id in _ids)
          TextButton(
            key: ValueKey(id),
            focusNode: controls[id],
            onPressed: () => _open(id),
            child: Text('Row $id'),
          ),
      ],
    ),
  );
}
