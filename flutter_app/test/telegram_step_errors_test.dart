import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/core/deep_link.dart';
import 'package:btmu/features/telegram/telegram_service.dart';

// 3.2 Lane A: Telegram failures name the step and never carry the bot
// token (it travels in the request URL, so a raw DioException string
// would print it), and the native bridge guards a missing plugin.
const _token = '123456:SECRET-TOKEN-VALUE';

DioException _dioError({
  int? status,
  DioExceptionType type = DioExceptionType.badResponse,
}) {
  final options = RequestOptions(
    path: 'https://api.telegram.org/bot$_token/getUpdates',
  );
  return DioException(
    requestOptions: options,
    type: type,
    response: status == null
        ? null
        : Response(requestOptions: options, statusCode: status),
    message: 'request to https://api.telegram.org/bot$_token/getUpdates failed',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('telegramStepFailure', () {
    test('names the step, the status, and never the token', () {
      final failure = telegramStepFailure(
        'Scanning the bot for audio',
        _dioError(status: 500),
      );
      expect(failure.message, contains('Scanning the bot for audio failed'));
      expect(failure.message, contains('500'));
      expect(failure.message, isNot(contains(_token)));
      expect(failure.toString(), isNot(contains(_token)));
      expect(failure.cause, isNull);
    });

    test('401 says the token was rejected, without printing it', () {
      final failure = telegramStepFailure(
        'Verifying the bot token',
        _dioError(status: 401),
      );
      expect(failure.message, contains('rejected the bot token'));
      expect(failure.message, isNot(contains(_token)));
    });

    test('409 and 429 explain themselves', () {
      expect(
        telegramStepFailure('Scanning', _dioError(status: 409)).message,
        contains('webhook'),
      );
      expect(
        telegramStepFailure('Scanning', _dioError(status: 429)).message,
        contains('rate-limiting'),
      );
    });

    test('timeouts and no connection are plain words', () {
      expect(
        telegramStepFailure(
          'Downloading',
          _dioError(type: DioExceptionType.receiveTimeout),
        ).message,
        contains('timed out'),
      );
      expect(
        telegramStepFailure(
          'Downloading',
          _dioError(type: DioExceptionType.connectionError),
        ).message,
        contains('no connection'),
      );
    });
  });

  test('the empty-queue note explains the 24 hour window', () {
    expect(telegramEmptyQueueNote, contains('24 hours'));
    expect(telegramEmptyQueueNote, contains('100'));
    expect(telegramEmptyQueueNote, isNot(contains(_token)));
  });

  group('native bridge guards', () {
    const channel = MethodChannel('btmu/native_bridge');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('a missing bridge means no initial link, not a throw', () async {
      // No mock handler at all: the pre-3.2 Android situation.
      expect(await BttNativeBridge().getInitialLink(), isNull);
    });

    test('a missing bridge opening a URL is a clear exception', () async {
      await expectLater(
        BttNativeBridge().openExternalUrl('https://t.me/example'),
        throwsA(isA<NativeBridgeUnavailable>()),
      );
    });

    test('a native no_handler error passes through with its code', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(code: 'no_handler');
          });
      await expectLater(
        BttNativeBridge().openExternalUrl('https://t.me/example'),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'no_handler'),
        ),
      );
    });

    test('getInitialLink returns what native captured', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            return call.method == 'getInitialLink' ? 'bttmu://siri/play' : null;
          });
      expect(await BttNativeBridge().getInitialLink(), 'bttmu://siri/play');
    });
  });
}
