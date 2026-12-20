import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:lbww_flutter/services/location_service.dart';

void main() {
  late _LocationPlatform platform;
  final original = GeolocatorPlatform.instance;
  setUp(() {
    platform = _LocationPlatform();
    GeolocatorPlatform.instance = platform;
  });
  tearDown(() => GeolocatorPlatform.instance = original);

  test('location is never sampled when services are disabled or permission is denied', () async {
    platform.enabled = false;
    expect(
      await LocationService.checkAndRequestLocationAvailability(),
      LocationLookupFailureReason.serviceDisabled.message,
    );
    expect(platform.permissionChecks, 0);

    platform.enabled = true;
    platform.permission = LocationPermission.denied;
    platform.afterPrompt = LocationPermission.denied;
    expect(
      (await LocationService.getCurrentLocationResult()).failure,
      LocationLookupFailureReason.permissionDenied,
    );
    expect(platform.prompts, 1);

    platform.permission = LocationPermission.deniedForever;
    expect(
      (await LocationService.getCurrentLocationResult()).failure,
      LocationLookupFailureReason.permissionDeniedForever,
    );
    expect(platform.prompts, 1);
    expect(platform.samples, 0);
  });

  test('a newly granted permission allows a location sample', () async {
    platform.permission = LocationPermission.denied;
    final position = await LocationService.getCurrentLocation();
    expect((position!.latitude, position.longitude), (-33.88, 151.2));
    expect((platform.prompts, platform.samples), (1, 1));
  });

  test('provider failure and timeout are distinguished', () async {
    platform.read = () async => throw StateError('GPS unavailable');
    expect(
      (await LocationService.getCurrentLocationResult()).failure,
      LocationLookupFailureReason.unavailable,
    );

    fakeAsync((time) {
      final pending = Completer<Position>();
      platform.read = () => pending.future;
      LocationLookupResult? result;
      unawaited(
        LocationService.getCurrentLocationResult().then((value) {
          result = value;
        }),
      );
      time.elapse(const Duration(seconds: 4));
      expect(result, isNull);
      time.elapse(const Duration(seconds: 1));
      expect(result?.failure, LocationLookupFailureReason.timeout);
    });
  });
}

class _LocationPlatform extends GeolocatorPlatform {
  bool enabled = true;
  LocationPermission permission = LocationPermission.whileInUse;
  LocationPermission afterPrompt = LocationPermission.whileInUse;
  int permissionChecks = 0;
  int prompts = 0;
  int samples = 0;

  Future<Position> Function() read = () async => Position(
    latitude: -33.88,
    longitude: 151.2,
    timestamp: DateTime.utc(2026, 11, 29),
    accuracy: 5,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );

  @override
  Future<bool> isLocationServiceEnabled() async => enabled;

  @override
  Future<LocationPermission> checkPermission() async {
    permissionChecks++;
    return permission;
  }

  @override
  Future<LocationPermission> requestPermission() async {
    prompts++;
    return afterPrompt;
  }

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) {
    samples++;
    return read();
  }
}
