import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lbww_flutter/constants/transport_modes.dart';
import 'package:lbww_flutter/nsw/adapters/tfnsw_transit_adapter.dart';
import 'package:lbww_flutter/transit/transit.dart';

const _origin = TransitStopRef(
  region: TransitRegion.nsw,
  provider: TransitProviderId.tfnsw,
  sourceId: TransitSourceId('sydneytrains'),
  stopId: 'A',
);
const _destination = TransitStopRef(
  region: TransitRegion.nsw,
  provider: TransitProviderId.tfnsw,
  sourceId: TransitSourceId('sydneytrains'),
  stopId: 'B',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const planner = TfnswJourneyPlanner();

  test(
    'TfNSW journey planning forwards local arrive-by settings and maps legs',
    () async {
      final requests = <Uri>[];
      final plan = await http.runWithClient(
        () => planner.planJourney(
          JourneyPlanRequest(
            origin: _origin,
            destination: _destination,
            when: DateTime.utc(2026, 11, 6, 23, 5),
            arrivalBased: true,
            accessibility: TransitAccessibility.stepFreeOnly,
            enabledModes: const [TransportMode.train, TransportMode.bus],
          ),
        ),
        () => MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            jsonEncode({
              'journeys': [
                {
                  'legs': [
                    {
                      'origin': {
                        'id': 'A',
                        'name': 'Alpha',
                        'coord': [151.2, -33.8],
                        'departureTimePlanned': '2026-11-07T09:30:00+11:00',
                        'departureTimeEstimated': '2026-11-07T09:34:00+11:00',
                      },
                      'destination': {
                        'id': 'X',
                        'name': 'Interchange',
                        'coord': [151.3, -33.9],
                        'arrivalTimePlanned': '2026-11-07T09:55:00+11:00',
                      },
                      'transportation': {
                        'id': 'T1',
                        'name': 'North Shore',
                        'number': 'T1',
                        'product': {'class': 1, 'name': 'Train'},
                        'destination': {'name': 'Hornsby'},
                      },
                      'isRealtimeControlled': true,
                    },
                    {
                      'origin': {'id': 'X', 'name': 'Interchange'},
                      'destination': {'id': 'B', 'name': 'Beta'},
                      'transportation': {
                        'product': {'class': 100, 'name': 'Walk'},
                      },
                    },
                  ],
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      final query = requests.single.queryParameters;
      expect(requests.single.path, '/v1/tp/trip');
      expect(query, containsPair('name_origin', 'A'));
      expect(query, containsPair('name_destination', 'B'));
      expect(query, containsPair('depArrMacro', 'arr'));
      expect(query, containsPair('itdDate', '20261107'));
      expect(query, containsPair('itdTime', '1005'));
      expect(query, containsPair('wheelchair', 'on'));
      expect(query, containsPair('exclMOT_9', '1'));
      expect(query, isNot(contains('exclMOT_5')));

      final legs = plan.journeys.single.legs;
      final train = legs.first;
      expect(train.origin.ref.stopId, 'A');
      expect(train.origin.latitude, -33.8);
      expect(train.origin.longitude, 151.2);
      expect(train.route?.shortName, 'T1');
      expect(train.mode, TransportMode.train);
      expect(train.label, 'Hornsby');
      expect(train.isRealtime, isTrue);
      expect(
        train.plannedDepartureTime?.toUtc(),
        DateTime.utc(2026, 11, 6, 22, 30),
      );
      expect(train.departureTime?.toUtc(), DateTime.utc(2026, 11, 6, 22, 34));
      expect(legs.last.isWalking, isTrue);
      expect(legs.last.route, isNull);
    },
  );

  test(
    'unsupported walking limits and empty modes avoid provider requests',
    () async {
      var requests = 0;
      await http.runWithClient(
        () async {
          await expectLater(
            planner.planJourney(
              const JourneyPlanRequest(
                origin: _origin,
                destination: _destination,
                walkingLimit: Duration(minutes: 10),
              ),
            ),
            throwsA(isA<UnsupportedCapability>()),
          );
          final disabled = await planner.planJourney(
            const JourneyPlanRequest(
              origin: _origin,
              destination: _destination,
              enabledModes: [],
            ),
          );
          expect(disabled.journeys, isEmpty);
        },
        () => MockClient((_) async {
          requests++;
          return http.Response('Unexpected network request', 404);
        }),
      );
      expect(requests, 0);
    },
  );

  test('provider errors become typed journey failures', () async {
    await http.runWithClient(
      () => expectLater(
        planner.planJourney(
          const JourneyPlanRequest(origin: _origin, destination: _destination),
        ),
        throwsA(
          isA<ProviderUnavailable>().having(
            (error) => error.message,
            'message',
            contains('404'),
          ),
        ),
      ),
      () => MockClient((_) async => http.Response('Not found', 404)),
    );
  });
}
