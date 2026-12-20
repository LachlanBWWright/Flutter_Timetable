import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lbww_flutter/constants/transport_modes.dart';
import 'package:lbww_flutter/models/manual_trip_models.dart';
import 'package:lbww_flutter/new_trip.dart';
import 'package:lbww_flutter/schema/database.dart';
import 'package:lbww_flutter/widgets/station_widgets.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    List<String> extraStops = const [],
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NewTripScreen(
          skipInitialLoad: true,
          initialStations: [
            for (final name in [
              'Central',
              'Town Hall',
              'Redfern',
              ...extraStops,
            ])
              Station(name: name, id: name, mode: TransportMode.train),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String target, String name) async {
    await tester.tap(find.byKey(ValueKey('trip-$target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'saving direct and interchange trips persists the selected stops',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync('save-trip-flow-');
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
      final database = (await tester.runAsync(() async {
        final database = AppDatabase();
        await database
            .customSelect('SELECT 1')
            .get()
            .timeout(const Duration(seconds: 5));
        return database;
      }))!;
      addTearDown(() async {
        await tester.runAsync(() async {
          await database.close().timeout(const Duration(seconds: 5));
          await directory.delete(recursive: true);
        });
        messenger.setMockMethodCallHandler(channel, null);
      });
      await open(tester);

      Future<List<Journey>> save(int expectedCount) async {
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Save trip'),
              )
              .onPressed,
          isNotNull,
        );
        await tester.tap(find.text('Save trip'));
        for (var i = 0; i < 100; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          if (find.text('Saving…').evaluate().isEmpty) break;
        }
        expect(find.text('Saving…'), findsNothing);
        final records = await tester.runAsync(
          () => database.getAllJourneys().timeout(const Duration(seconds: 5)),
        );
        expect(records, hasLength(expectedCount));
        await tester.pumpAndSettle();
        return records!;
      }

      await choose(tester, 'origin', 'Central');
      await choose(tester, 'destination', 'Town Hall');
      final direct = (await save(1)).single;
      expect((direct.originId, direct.destinationId), ('Central', 'Town Hall'));
      expect(direct.savedTripType, SavedTripType.direct);
      expect(direct.savedMode, TransportMode.train);

      await choose(tester, 'origin', 'Central');
      await choose(tester, 'destination', 'Town Hall');
      await tester.tap(find.text('Add interchange'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, -350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Redfern'));
      await tester.pumpAndSettle();
      final manual = (await save(2))
          .singleWhere((record) => record.isManualMultiLeg);
      final definition = manual.manualTripDefinition!;
      expect(definition.orderedStops.map((stop) => stop.id), [
        'Central',
        'Redfern',
        'Town Hall',
      ]);
      expect(definition.legs.map((leg) => leg.mode), [
        TransportMode.train,
        TransportMode.train,
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('form opens picker and cancellation preserves both endpoints', (
    tester,
  ) async {
    await open(tester);
    expect(find.byType(TabBar), findsNothing);
    await choose(tester, 'destination', 'Town Hall');
    expect(find.text('Town Hall'), findsOneWidget);
    await choose(tester, 'origin', 'Central');
    expect(find.text('Central'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    await tester.tap(find.byKey(const ValueKey('trip-origin')));
    await tester.pumpAndSettle();
    expect(find.text('Choose starting stop'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Central'), findsOneWidget);
    expect(find.text('Town Hall'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear starting stop'));
    await tester.pumpAndSettle();
    expect(find.text('Central'), findsNothing);
    expect(find.text('Town Hall'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker retains list scroll when reopened', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('trip-origin')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -250));
    await tester.pumpAndSettle();
    final before = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position
        .pixels;
    expect(before, greaterThan(0));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('trip-destination')));
    await tester.pumpAndSettle();
    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable).last)
          .position
          .pixels,
      before,
    );
  });

  testWidgets('picker keeps its search when reopened', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('trip-origin')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Central');
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('trip-destination')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Central',
    );
    await tester.tap(find.text('Central').first);
    await tester.pumpAndSettle();
    expect(find.text('Central'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
  });

  testWidgets('interchanges can be reordered, replaced, and removed', (
    tester,
  ) async {
    await open(tester, extraStops: ['Museum', 'Wynyard']);
    await choose(tester, 'origin', 'Central');
    await choose(tester, 'destination', 'Town Hall');

    Future<void> selectPickerStop(String name) async {
      await tester.pumpAndSettle();
      final stop = find.text(name);
      if (stop.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          stop,
          200,
          scrollable: find.byType(Scrollable).last,
        );
      }
      await tester.ensureVisible(stop);
      await tester.pumpAndSettle();
      await tester.tap(stop);
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Add interchange').last);
    await selectPickerStop('Museum');
    await tester.tap(find.text('Add interchange').last);
    await selectPickerStop('Redfern');

    Finder interchange(int index) =>
        find.byKey(ValueKey('trip-editInterchange-$index'));
    Finder stopInRow(int index, String name) =>
        find.descendant(of: interchange(index), matching: find.text(name));

    Future<void> useMenu(int index, String action) async {
      final menu = find.descendant(
        of: interchange(index),
        matching: find.byTooltip('Interchange options'),
      );
      await tester.ensureVisible(menu);
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    await useMenu(1, 'Move up');
    expect(stopInRow(0, 'Redfern'), findsOneWidget);
    expect(stopInRow(1, 'Museum'), findsOneWidget);
    await tester.tap(interchange(0));
    await selectPickerStop('Wynyard');
    expect(stopInRow(0, 'Wynyard'), findsOneWidget);

    await useMenu(1, 'Remove interchange');
    expect(interchange(1), findsNothing);
    expect(stopInRow(0, 'Wynyard'), findsOneWidget);
    expect(find.text('Central'), findsOneWidget);
    expect(find.text('Town Hall'), findsOneWidget);
  });

  testWidgets('interchange uses same picker and endpoint changes preserve it', (
    tester,
  ) async {
    await open(tester);
    await choose(tester, 'origin', 'Central');
    await choose(tester, 'destination', 'Town Hall');
    await tester.tap(find.text('Add interchange'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Redfern'));
    await tester.pumpAndSettle();
    expect(find.text('Interchange 1'), findsOneWidget);
    expect(find.text('Redfern'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('trip-editInterchange-0')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear destination'));
    await tester.pumpAndSettle();
    expect(find.text('Redfern'), findsOneWidget);
    expect(find.text('Central'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
