// Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE_HW file.

// Widget-level tests for the OHOS flex-overflow AutoFitScale wrapper
// injected around route pages in ModalRoute (see routes.dart). Rendering
// behavior is covered by test/rendering/auto_fit_scale_test.dart and
// test/material/auto_fit_scale_test.dart; this file covers how the wrapper
// interacts with route transitions and popup anchoring.

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
// ignore: implementation_imports
import 'package:flutter/src/rendering/auto_fit_scale.dart'; // RenderAutoFitScale is @internal
// ignore: implementation_imports
import 'package:flutter/src/widgets/basic.dart'; // AutoFitScale is @internal
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('does not move CupertinoModalPopup off the bottom', (WidgetTester tester) async {
    // Regression test for the bug where the CupertinoPicker popup (shown
    // via showCupertinoModalPopup) flipped from the bottom of the screen to
    // the top once the AutoFitScale wrapper was enabled. Popup routes are
    // no longer excluded from wrapping, so this verifies that the wrapped
    // popup keeps its bottom anchoring: when no overflow is detected,
    // RenderAutoFitScale sizes itself to the (constrained) child size
    // instead of the full available area, so the bottom-anchored Align +
    // FractionalTranslation transition keeps the popup at the bottom.
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    await tester.pumpWidget(
      CupertinoApp(
        home: CupertinoPageScaffold(
          navigationBar: const CupertinoNavigationBar(middle: Text('Home')),
          child: Center(
            child: CupertinoButton(
              onPressed: () {
                showCupertinoModalPopup<void>(
                  context: tester.element(find.byType(CupertinoButton)),
                  builder: (BuildContext context) {
                    return Container(
                      height: 300,
                      color: const Color(0xFFFFFFFF),
                      child: Column(
                        children: <Widget>[
                          Expanded(
                            child: CupertinoPicker(
                              itemExtent: 40,
                              onSelectedItemChanged: (int i) {},
                              children: const <Widget>[
                                Center(child: Text('Item 1')),
                                Center(child: Text('Item 2')),
                                Center(child: Text('Item 3')),
                                Center(child: Text('Item 4')),
                                Center(child: Text('Item 5')),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
              child: const Text('Show popup'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show popup'));
    await tester.pumpAndSettle();

    final Finder popup = find.byType(CupertinoPicker);
    expect(popup, findsOneWidget);

    final double screenHeight = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final double popupBottom = tester.getBottomLeft(popup).dy;
    // The popup must occupy the bottom 300px of the screen, not be pinned
    // to the top (which is what a wrapped transition layer caused before
    // the fix: the Align's box was zero-sized).
    expect(popupBottom, moreOrLessEquals(screenHeight, epsilon: 0.5));

    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('keeps a bottom-anchored fixed-height PageRouteBuilder child at the bottom', (
    WidgetTester tester,
  ) async {
    // PageRouteBuilder pages ARE wrapped. A
    // fixed-height, bottom-anchored child must keep its correct position:
    // with no overflow and scale == 1, RenderAutoFitScale sizes itself to
    // the (constrained) child size instead of the full available area, so
    // the bottom-anchored Align + FractionalTranslation transition keeps
    // the sheet pinned to the bottom of the screen instead of jumping to
    // the top ("second line of defense").
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: const Scaffold(body: SizedBox()),
        onGenerateRoute: (RouteSettings settings) {
          return PageRouteBuilder<void>(
            settings: settings,
            opaque: false,
            pageBuilder:
                (
                  BuildContext context,
                  Animation<double> animation,
                  Animation<double> secondaryAnimation,
                ) => Material(
                  color: Colors.white,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    key: const Key('sheet'),
                    height: 280,
                    child: Column(
                      children: <Widget>[
                        const ListTile(
                          title: Text('half sheet'),
                          subtitle: Text('bottom anchored'),
                        ),
                        const Expanded(child: Center(child: Text('content 280px'))),
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('close'),
                        ),
                      ],
                    ),
                  ),
                ),
            transitionsBuilder:
                (
                  BuildContext context,
                  Animation<double> animation,
                  Animation<double> secondaryAnimation,
                  Widget child,
                ) => Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionalTranslation(
                    translation: Tween<Offset>(
                      begin: const Offset(0, 1),
                      end: Offset.zero,
                    ).evaluate(animation),
                    child: child,
                  ),
                ),
          );
        },
        initialRoute: '/scenario13_sheet',
      ),
    );
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
    final RenderBox box = tester.renderObject(find.byKey(const Key('sheet')));
    expect(
      box.localToGlobal(Offset.zero).dy + box.size.height,
      moreOrLessEquals(600.0, epsilon: 1.0),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps a bottom-anchored inner-overflowing sheet at the bottom in release geometry', (
    WidgetTester tester,
  ) async {
    // Same shape as the test above, but the fixed-height sheet's content
    // overflows the sheet itself (170 + 170 > 280): the truncation happens
    // inside a fixed-height descendant, not at the page level, so the
    // inner-overflow gate must keep release (debugScaleOverride) reporting
    // the sheet size — the bottom anchor is preserved instead of the sheet
    // jumping to the top like a full-screen scaled page.
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      RenderAutoFitScale.debugScaleOverride = null;
    });
    RenderAutoFitScale.debugScaleOverride = true;
    await tester.pumpWidget(
      MaterialApp(
        home: const Scaffold(body: SizedBox()),
        onGenerateRoute: (RouteSettings settings) {
          return PageRouteBuilder<void>(
            settings: settings,
            opaque: false,
            pageBuilder:
                (
                  BuildContext context,
                  Animation<double> animation,
                  Animation<double> secondaryAnimation,
                ) => const Material(
                  color: Colors.white,
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    key: Key('overflowing_sheet'),
                    width: 300,
                    height: 280,
                    child: Column(children: <Widget>[SizedBox(height: 170), SizedBox(height: 170)]),
                  ),
                ),
            transitionsBuilder:
                (
                  BuildContext context,
                  Animation<double> animation,
                  Animation<double> secondaryAnimation,
                  Widget child,
                ) => Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionalTranslation(
                    translation: Tween<Offset>(
                      begin: const Offset(0, 1),
                      end: Offset.zero,
                    ).evaluate(animation),
                    child: child,
                  ),
                ),
          );
        },
        initialRoute: '/scenario14_sheet',
      ),
    );
    await tester.pumpAndSettle();

    final RenderBox box = tester.renderObject(find.byKey(const Key('overflowing_sheet')));
    expect(box.localToGlobal(Offset.zero).dy, moreOrLessEquals(320.0, epsilon: 1.0));
    expect(
      box.localToGlobal(Offset.zero).dy + box.size.height,
      moreOrLessEquals(600.0, epsilon: 1.0),
    );
    // The sheet route IS wrapped (its wrapper is an ancestor)...
    expect(
      find.descendant(
        of: find.byKey(const Key('overflowing_sheet')),
        matching: find.byType(AutoFitScale),
      ),
      findsNothing,
    );
    expect(find.byType(AutoFitScale), findsWidgets);
    // ...and its wrapper must not have entered a scaled state.
    final RenderBox wrapper = tester.renderObject(find.byType(AutoFitScale).last);
    expect(wrapper.size, equals(box.size));
    // We are in debug mode (debugScaleOverride only overrides the scaling
    // decision), so the inner Flex overflow is still reported — release
    // geometry matches, but the stripes diagnostic stays visible in debug.
    expect(tester.takeException(), isA<FlutterError>());
    // Reset before teardown: the binding's invariants check runs before
    // addTearDown callbacks and flags leftover debug-variable changes.
    RenderAutoFitScale.debugScaleOverride = null;
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('injects the wrapper for page routes on ohos', (WidgetTester tester) async {
    // Structural contract: on OHOS, both page routes (including
    // PageRouteBuilder) and popup routes are wrapped in AutoFitScale.
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox(height: 100))));
    await tester.pumpAndSettle();

    expect(find.byType(AutoFitScale), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('does not inject the wrapper on other platforms', (WidgetTester tester) async {
    // Structurally guards the platform gate of the injection: without the
    // ohos override the default test platform is android, so no AutoFitScale
    // may appear anywhere in the tree.
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox(height: 100))));
    await tester.pumpAndSettle();

    expect(find.byType(AutoFitScale), findsNothing);
  });

  testWidgets('injects the wrapper for popup routes too', (WidgetTester tester) async {
    // Structural contract: popup routes (dialogs, bottom sheets,
    // CupertinoModalPopup, ...) are wrapped like page routes (review
    // decision: exclusion was removed because no mechanism covers all
    // popup overflow scenarios, especially fully custom widgets). The home
    // page contributes one wrapper; opening a dialog or a bottom sheet
    // must add another one wrapping the popup content.
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Material(child: Center(child: Text('home'))),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AutoFitScale), findsOneWidget); // home page only

    // Dialog.
    showDialog<void>(
      context: tester.element(find.text('home')),
      builder: (BuildContext context) => const AlertDialog(title: Text('dialog')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AutoFitScale), findsNWidgets(2));
    expect(
      find.ancestor(of: find.byType(AlertDialog), matching: find.byType(AutoFitScale)),
      findsOneWidget,
    );
    Navigator.of(tester.element(find.text('home'))).pop();
    await tester.pumpAndSettle();

    // Bottom sheet.
    showModalBottomSheet<void>(
      context: tester.element(find.text('home')),
      builder: (BuildContext context) => const SizedBox(height: 200, child: Text('sheet')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AutoFitScale), findsNWidgets(2));
    expect(
      find.ancestor(of: find.byType(BottomSheet), matching: find.byType(AutoFitScale)),
      findsOneWidget,
    );
    Navigator.of(tester.element(find.text('home'))).pop();
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('clears RenderFlex overflow on an overflowing page', (WidgetTester tester) async {
    // End-to-end: a page whose content overflows the (600px) test screen
    // must not report "A RenderFlex overflowed by N pixels". In release
    // mode (simulated here via debugScaleOverride) the wrapper re-lays out
    // the child with enlarged constraints so the overflow clears.
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    RenderAutoFitScale.debugScaleOverride = true;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      RenderAutoFitScale.debugScaleOverride = null;
    });
    // Total content height 700px (not more, so the required scale
    // 600/700 ≈ 0.857 stays above minScaleFactor 0.85 and is not clamped:
    // a clamped scale intentionally keeps some overflow).
    await tester.pumpWidget(
      const MaterialApp(
        home: Column(
          children: <Widget>[
            ColoredBox(color: Color(0xFFFF0000), child: SizedBox(height: 350, width: 100)),
            ColoredBox(color: Color(0xFF00FF00), child: SizedBox(height: 350, width: 100)),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AutoFitScale), findsOneWidget);
    expect(tester.takeException(), isNull); // no RenderFlex overflow error
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('keeps hit testing accurate through the wrapper', (WidgetTester tester) async {
    // End-to-end: with content overflowing the (600px) test screen and the
    // release scaling path active (debugScaleOverride), taps on visible
    // widgets must still resolve to the correct handlers through the paint
    // transform applied by the wrapper.
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    RenderAutoFitScale.debugScaleOverride = true;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      RenderAutoFitScale.debugScaleOverride = null;
    });
    var pressed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: <Widget>[
            TextButton(onPressed: () => pressed = true, child: const Text('button')),
            const ColoredBox(
              color: Color(0xFFFF0000),
              // Column total ~648px: scale 600/648 ≈ 0.926, above
              // minScaleFactor 0.85, so the scale is not clamped.
              child: SizedBox(height: 648, width: 100),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AutoFitScale), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('button'));
    await tester.pump();
    expect(pressed, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });
}
