import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:promoter_kiosk/modules/tnv_tracker/features/tracking/data/display_photos.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/modules/tnv_tracker/features/tracking/presentation/tracker_screen.dart';
import 'package:promoter_kiosk/modules/tnv_tracker/features/tracking/data/india_locations.dart';
import 'package:promoter_kiosk/modules/tnv_tracker/features/tracking/presentation/india_location_fields.dart';

class _Tokens extends TokenStore {
  _Tokens(this.currentRole) : super(const FlutterSecureStorage());
  final String currentRole;

  @override
  Future<String> role() async => currentRole;

  @override
  Future<String?> lastLoginName() async => 'Test User';

  @override
  Future<String?> userId() async => 'asm-1';

  @override
  Future<Map<String, dynamic>> trackerPreferences(String owner) async => {};
}

class _Images extends ImagePickerPlatform {
  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    final pixel = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    return [XFile.fromData(pixel), XFile.fromData(pixel)];
  }
}

class _Api extends ApiClient {
  Uint8List? uploaded;
  _Api(super.tokens);
  Map<String, dynamic>? saved;

  @override
  Future<List<Map<String, dynamic>>> storePhotos(
    int serial, {
    String? owner,
  }) async => [
    {'displaySerial': serial, 'id': 'previous', 'current': false},
  ];

  @override
  Future<Uint8List> trackerPhoto(
    String tracker,
    int serial, {
    String? owner,
    String? id,
  }) async {
    expect(id, 'previous');
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
  }

  @override
  Future<int> saveTracker(
    String tracker,
    Map<String, dynamic> activity,
    Uint8List? photo, {
    String? owner,
    String? operationId,
  }) async {
    uploaded = photo;
    saved = activity;
    return 3;
  }

  @override
  Future<Map<String, dynamic>> tracker(
    String tracker,
    int year, {
    String? owner,
  }) async {
    final travel = tracker == 'travel';
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    return {
      'zoneStates': {
        'WEST01': ['MH', 'GJ'],
        'NORTH04': ['DL'],
      },
      'people': [
        {'id': 'asm-1', 'name': 'Test ASM'},
      ],
      'masters': {
        'brands': ['Loacker'],
        'stores': [
          {'name': 'Central Store', 'city': 'Mumbai'},
        ],
      },
      'rows': [
        {
          'serial': 2,
          'asmId': 'other',
          'city': 'Delhi',
          'start': today,
          'end': today,
          'status': 'Planned',
          'store': 'Another outlet',
        },
        {
          'serial': 1,
          'revision': 1,
          'asmId': 'asm-1',
          'asmName': 'Test ASM',
          'city': 'Mumbai',
          'start': today,
          'end': today,
          'status': 'Planned',
          if (travel) 'purpose': 'Retail visit',
          if (!travel) ...{
            'brand': 'Loacker',
            'store': 'Central Store',
            'displayType': 'Gondola',
            'hasPhoto': true,
            'photoExpiresAt': '2020-01-01T00:00:00Z',
          },
        },
      ],
    };
  }
}

Future<void> _open(WidgetTester tester, String role) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 780);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final tokens = _Tokens(role);
  await tester.pumpWidget(
    MultiRepositoryProvider(
      providers: [
        RepositoryProvider<TokenStore>.value(value: tokens),
        RepositoryProvider<ApiClient>.value(value: _Api(tokens)),
      ],
      child: MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const TrackerScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final configFile = File('.dart_tool/package_config.json').absolute;
    final config =
        jsonDecode(await configFile.readAsString()) as Map<String, dynamic>;
    final flutter = (config['packages'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((package) => package['name'] == 'flutter');
    final root = configFile.uri
        .resolve('${flutter['rootUri']}/')
        .resolve('../../bin/cache/artifacts/material_fonts/');
    final loader = FontLoader('Roboto');
    for (final weight in ['regular', 'medium', 'bold']) {
      loader.addFont(
        File.fromUri(
          root.resolve('roboto-$weight.ttf'),
        ).readAsBytes().then(ByteData.sublistView),
      );
    }
    await loader.load();
  });
  testWidgets('Small phone can scroll Home and start a trip', (tester) async {
    await _open(tester, 'ASM');
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(find.text('Mumbai'), findsOneWidget);
    expect(find.text('Recent visits'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, 250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan a trip'));
    await tester.pumpAndSettle();
    expect(find.text('Save trip'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ASM sees a phone-friendly travel agenda and can switch to visibility',
    (tester) async {
      await _open(tester, 'ASM');
      expect(find.text('Next 7 days'), findsOneWidget);
      expect(find.text('Mumbai'), findsOneWidget);
      expect(find.text('Plan a trip'), findsOneWidget);
      expect(find.text('Add display'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Visit'));
      await tester.pumpAndSettle();
      expect(find.text('Travel Plan'), findsOneWidget);
      expect(find.text('Mumbai'), findsOneWidget);
      expect(find.byTooltip('Plan a trip'), findsOneWidget);
      expect(tester.takeException(), isNull);
      Future<void> filter(bool reset) async {
        await tester.tap(
          find.byTooltip(reset ? 'Filters applied' : 'Filters and search'),
        );
        await tester.pumpAndSettle();
        if (reset) {
          await tester.ensureVisible(find.text('Reset filters'));
          await tester.tap(find.text('Reset filters'));
        } else {
          await tester.enterText(find.byType(TextField).first, 'Missing city');
        }
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Apply filters'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply filters'));
      }

      await filter(false);
      await tester.pumpAndSettle();
      expect(find.text('No trips found'), findsOneWidget);
      await filter(true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Store'));
      await tester.pumpAndSettle();
      expect(find.text('Store Visibility'), findsOneWidget);
      expect(find.text('Central Store'), findsOneWidget);
      expect(find.byTooltip('Add visibility'), findsOneWidget);
      await filter(false);
      await tester.pumpAndSettle();
      expect(find.text('No store visibility found'), findsOneWidget);
      expect(find.text('Central Store'), findsNothing);
      await filter(true);
      await tester.pumpAndSettle();
      expect(find.text('Central Store'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final role in ['ASM', 'HO', 'BRAND_MANAGER']) {
    testWidgets('$role has a personal seven-day trip form', (tester) async {
      await _open(tester, role);
      expect(find.text('Delhi'), findsNothing);
      await tester.tap(find.text('Plan a trip'));
      await tester.pumpAndSettle();
      expect(find.text('Name'), findsNothing);
      expect(find.text('Schedule & status'), findsOneWidget);
      final end = DateTime.now().add(const Duration(days: 6));
      expect(find.text(DateFormat('d MMM yyyy').format(end)), findsOneWidget);
    });
  }

  testWidgets('store photo warning opens a dedicated replacement screen', (
    tester,
  ) async {
    await _open(tester, 'ASM');
    await tester.tap(find.text('Store'));
    await tester.pumpAndSettle();
    expect(find.text('Please take a new store photo.'), findsOneWidget);
    await tester.ensureVisible(find.text('Update photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update photo'));
    await tester.pumpAndSettle();
    expect(find.text('Update store photos'), findsOneWidget);
    expect(find.text('Take photo'), findsOneWidget);
    expect(find.text('Previous photo'), findsOneWidget);
    expect(find.byTooltip('View display photo'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save photos'),
          )
          .onPressed,
      isNull,
    );
    expect(find.text('Outlet name'), findsNothing);
    final api =
        tester.element(find.text('Save photos')).read<ApiClient>() as _Api;
    final previous = ImagePickerPlatform.instance;
    addTearDown(() => ImagePickerPlatform.instance = previous);
    ImagePickerPlatform.instance = _Images();
    final choose = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Choose photos'),
    );
    await tester.runAsync(choose.onPressed! as Future<void> Function());
    await tester.pumpAndSettle();
    expect(find.text('Please take a new store photo.'), findsNothing);
    await tester.tap(find.text('Save photos'));
    await tester.pumpAndSettle();
    expect(api.saved?['serial'], 1);
    expect(api.saved?['store'], 'Central Store');
    expect(DisplayPhotos.unpack(api.uploaded!), hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('brand manager has a personal display editor', (tester) async {
    await _open(tester, 'BRAND_MANAGER');
    expect(find.text('Plan a trip'), findsOneWidget);
    await tester.tap(find.text('Store'));
    await tester.pumpAndSettle();
    expect(find.text('Central Store'), findsOneWidget);
    expect(find.text('Test ASM'), findsNothing);
    expect(find.text('Another outlet'), findsNothing);
    expect(find.text('Travel'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      await IndiaLocations.allCities();
      final states = await IndiaLocations.states();
      expect(states.any((state) => state['name'] == 'Maharashtra'), isTrue);
      expect(await IndiaLocations.cities('MH'), contains('Mumbai'));
    });
    await tester.tap(find.byTooltip('Add visibility'));
    await tester.pumpAndSettle();
    expect(find.text('Add display'), findsOneWidget);
    expect(find.text('Save display'), findsOneWidget);
    expect(find.text('Name'), findsNothing);
    expect(find.text('Schedule & status'), findsNothing);
    expect(find.text('Schedule'), findsOneWidget);
    final duration = find.widgetWithText(TextFormField, 'Duration (days)');
    expect(
      tester.getCenter(duration).dx,
      greaterThan(tester.getCenter(find.text('Start date')).dx),
    );
    await tester.enterText(duration, '7');
    await tester.tap(find.byIcon(Icons.calendar_today_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final now = DateTime.now();
    expect(
      find.text(
        DateFormat('d MMM yyyy').format(DateTime(now.year, now.month, 15)),
      ),
      findsOneWidget,
    );
    expect(find.text('7'), findsOneWidget);
    expect(find.text('Store photos (required)'), findsOneWidget);
    expect(find.text('Outlet name'), findsOneWidget);
    expect(find.text('State / UT'), findsNothing);
    expect(find.text('Zone'), findsOneWidget);
    expect(find.text('City'), findsOneWidget);
    final location = find.descendant(
      of: find.byType(IndiaLocationFields),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(location.first, 'west01');
    await tester.pumpAndSettle();
    await tester.tap(find.text('WEST01'));
    await tester.pumpAndSettle();
    await tester.enterText(location.last, 'Mumb');
    await tester.pumpAndSettle();
    expect(find.text('Maharashtra'), findsWidgets);
    await tester.tap(find.text('Add display'));
    await tester.pumpAndSettle();
    expect(find.text('Maharashtra'), findsNothing);
    expect(find.text('Mumb'), findsOneWidget);
    await tester.enterText(location.last, 'Mumba');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mumbai').last);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(find.text('Brand'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Loacker').last);
    await tester.pumpAndSettle();
    expect(find.text('Mumbai'), findsOneWidget);
    expect(find.text('Maharashtra'), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    final api = tester.element(duration).read<ApiClient>() as _Api;
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Outlet name'),
      'Test store',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Visibility type'),
      'Gond',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gondola').last);
    await tester.pumpAndSettle();
    final channelField = find.widgetWithText(
      DropdownButtonFormField<String>,
      'Channel',
    );
    await tester.ensureVisible(channelField);
    await tester.pumpAndSettle();
    await tester.tap(channelField);
    await tester.pumpAndSettle();
    for (final channel in ['GT', 'MT', 'Ecom']) {
      expect(find.text(channel), findsWidgets);
    }
    await tester.tap(find.text('Ecom').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save display'));
    await tester.pumpAndSettle();
    expect(api.saved, isNull);
    expect(find.text('Add at least one new store photo.'), findsOneWidget);
    final previous = ImagePickerPlatform.instance;
    addTearDown(() => ImagePickerPlatform.instance = previous);
    ImagePickerPlatform.instance = _Images();
    await tester.ensureVisible(find.text('Choose photos'));
    await tester.pumpAndSettle();
    // Await the real compression isolate outside the widget test's fake clock.
    final choose = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Choose photos'),
    );
    await tester.runAsync(choose.onPressed! as Future<void> Function());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save display'));
    await tester.pumpAndSettle();
    final uploaded = DisplayPhotos.unpack(api.uploaded!);
    expect(uploaded, hasLength(2));
    for (final image in uploaded) {
      expect(image.take(2), [0xff, 0xd8]);
      expect(image.length, lessThanOrEqualTo(250 * 1024));
    }
    expect(api.saved?['channel'], 'Ecom');
    final iso = DateFormat('yyyy-MM-dd');
    expect(api.saved?['start'], iso.format(DateTime(now.year, now.month, 15)));
    expect(api.saved?['end'], iso.format(DateTime(now.year, now.month, 21)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('zone and city searches accept suggestions and typed cities', (
    tester,
  ) async {
    await tester.runAsync(IndiaLocations.allCities);
    final form = GlobalKey<FormState>();
    var city = '';
    var zone = '';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Form(
            key: form,
            child: IndiaLocationFields(
              value: '',
              existing: const {
                'WEST01': ['Mumbai, Maharashtra'],
              },
              onChanged: (value) => city = value,
              zone: '',
              onZoneChanged: (value) => zone = value,
              zoneStates: const {
                'WEST01': ['MH', 'GJ'],
                'NORTH04': ['DL'],
              },
            ),
          ),
        ),
      ),
    );
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'west01');
    await tester.pumpAndSettle();
    await tester.tap(find.text('WEST01'));
    await tester.pumpAndSettle();
    expect(zone, 'WEST01');
    await tester.enterText(fields.last, 'Mumb');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mumbai'));
    await tester.pumpAndSettle();
    expect(city, 'Mumbai, Maharashtra');
    await tester.enterText(fields.last, 'New Township');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maharashtra'));
    await tester.pumpAndSettle();
    expect(city, 'New Township, Maharashtra');
    expect(form.currentState!.validate(), isTrue);
    await tester.enterText(fields.first, 'north04');
    await tester.pumpAndSettle();
    await tester.tap(find.text('NORTH04'));
    await tester.pumpAndSettle();
    expect(zone, 'NORTH04');
    expect(city, isEmpty);
    await tester.enterText(fields.last, 'Mumb');
    await tester.pumpAndSettle();
    expect(find.text('Mumbai'), findsNothing);
  });
}
