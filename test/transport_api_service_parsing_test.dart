import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lbww_flutter/services/transport_api_service.dart';

void main() {
  test(
    'walking legs retain platform instructions and skip invalid entries',
    () {
      final journey = TripJourney.fromJson({
        'legs': [
          {
            'origin': {'id': 'A', 'name': 'Concourses'},
            'destination': {'id': 'B', 'name': 'Platform 4'},
            'footPathInfo': [
              null,
              {
                'duration': '95',
                'position': 'between',
                'footPathElem': [
                  {
                    'type': 'LIFT',
                    'description': 'Take the lift to platform 4',
                    'level': 'platform',
                    'levelFrom': '0',
                    'levelTo': 1,
                    'origin': {
                      'area': '2',
                      'georef': 'entrance',
                      'platform': '1',
                      'location': {
                        'id': 'lift-a',
                        'type': 'point',
                        'coord': [-33.88, 151.20],
                      },
                    },
                    'destination': {
                      'area': 3,
                      'georef': 'exit',
                      'platform': '4',
                      'location': {
                        'id': 'lift-b',
                        'type': 'point',
                        'coord': [-33.89, 151.21],
                      },
                    },
                  },
                  {'type': 'WALK', 'origin': false, 'destination': []},
                ],
              },
            ],
          },
        ],
      });

      final path = journey.legs.single.footPathInfo!.single;
      expect(path.duration, 95);
      expect(path.position, 'between');
      final lift = path.footPathElem!.first;
      expect(lift.description, 'Take the lift to platform 4');
      expect(lift.level, 'platform');
      expect((lift.levelFrom, lift.levelTo), (0, 1));
      expect(
        (lift.origin!.area, lift.origin!.georef, lift.origin!.platform),
        (2, 'entrance', 1),
      );
      expect(lift.origin!.location!.coord, [-33.88, 151.20]);
      expect(
        (
          lift.destination!.area,
          lift.destination!.georef,
          lift.destination!.platform,
        ),
        (3, 'exit', 4),
      );
      expect(lift.destination!.location!.id, 'lift-b');
      expect(lift.destination!.location!.type, 'point');
      expect(path.footPathElem!.last.origin, isNull);
      expect(path.footPathElem!.last.destination, isNull);
    },
  );

  test(
    'TripJourney.fromJson preserves rawJson on trip, leg, and stops',
    () async {
      final file = File('lib/trip_leg_raw_json.json');
      final contents = await file.readAsString();
      final data = jsonDecode(contents) as Map<String, dynamic>;

      final trip = TripJourney.fromJson(data);
      expect(trip.rawJson, isNotNull);
      expect(trip.rawJson['rating'], equals(0));
      // Verify we parsed at least one leg and that parsed count does not
      // exceed the count in the raw JSON (malformed legs may be skipped).
      final rawLegs = (data['legs'] as List?) ?? [];
      expect(trip.legs.isNotEmpty, isTrue);
      expect(trip.legs.length, lessThanOrEqualTo(rawLegs.length));

      final leg = trip.legs.first;
      expect(leg.rawJson, isNotNull);
      expect(leg.rawJson['isRealtimeControlled'], equals(true));

      final origin = leg.origin;
      expect(origin.rawJson, isNotNull);
      expect(origin.rawJson['isGlobalId'], equals(true));
      expect(origin.rawJson['niveau'], equals(1));

      final dest = leg.destination;
      expect(dest.rawJson, isNotNull);
      expect(dest.rawJson['isGlobalId'], equals(true));
      expect(dest.rawJson['niveau'], equals(-1));

      final trans = leg.transportation;
      expect(trans, isNotNull);
      expect(trans?.rawJson, isNotNull);
      expect(
        (trans?.rawJson['properties']
            as Map<String, dynamic>?)?['RealtimeTripId'],
        isNotNull,
      );
    },
  );

  test('GetTripsResponse.fromJson defaults essential outputs to non-null', () {
    final response = GetTripsResponse.fromJson(const <String, dynamic>{});

    expect(response.tripJourneys, isEmpty);
    expect(response.systemMessages.responseMessages, isEmpty);
    expect(response.version, isEmpty);
    expect(response.rawJson, isEmpty);
  });
}
