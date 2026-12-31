import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/app_settings.dart';
import 'package:my_notes/services/ai_study_service.dart';

void main() {
  test(
    'study helper rejects HTTP errors without waiting for a stalled body',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final finish = Completer<void>();
      server.listen((request) async {
        await request.drain<void>();
        final response = request.response;
        response.statusCode = 503;
        response.bufferOutput = false;
        response.write('unavailable');
        await response.flush();
        await finish.future;
        await response.close().catchError((_) {});
      });
      try {
        final answer = AiStudyService.askStudyHelper(
          settings: AppSettings(
            aiEndpoint: 'http://127.0.0.1:${server.port}',
            aiModel: 'local',
          ),
          pageContextText: 'Notes',
          prompt: 'Summarize',
        );
        await expectLater(
          answer.timeout(const Duration(seconds: 5)),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('503'),
            ),
          ),
        );
      } finally {
        finish.complete();
        await server.close(force: true);
      }
    },
  );

  test('resolveRequestTarget normalizes Gemini and OpenAI-compatible URLs', () {
    final gDefault = AiStudyService.resolveRequestTarget(
      'https://generativelanguage.googleapis.com/v1beta',
      'gemini-2.5-flash',
    );
    expect(gDefault.isGemini, isTrue);
    expect(
      gDefault.uri.toString(),
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
    );

    final gBare = AiStudyService.resolveRequestTarget(
      'https://generativelanguage.googleapis.com///',
      'models/gemini-2.5-flash',
    );
    expect(gBare.isGemini, isTrue);
    expect(
      gBare.uri.toString(),
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
    );

    final gFull = AiStudyService.resolveRequestTarget(
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent',
      'gemini-2.5-flash',
    );
    expect(gFull.isGemini, isTrue);
    expect(
      gFull.uri.toString(),
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
    );

    final gModels = AiStudyService.resolveRequestTarget(
      'https://generativelanguage.googleapis.com/v1/models/',
      'gemini-2.5-pro',
    );
    expect(gModels.isGemini, isTrue);
    expect(
      gModels.uri.toString(),
      'https://generativelanguage.googleapis.com/v1/models/gemini-2.5-pro:generateContent',
    );

    final gOpenAi = AiStudyService.resolveRequestTarget(
      'https://generativelanguage.googleapis.com/v1beta/openai',
      'gemini-2.5-flash',
    );
    expect(gOpenAi.isGemini, isFalse);
    expect(
      gOpenAi.uri.toString(),
      'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
    );

    final gOpenAiFull = AiStudyService.resolveRequestTarget(
      'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions/',
      'gemini-2.5-flash',
    );
    expect(gOpenAiFull.isGemini, isFalse);
    expect(
      gOpenAiFull.uri.toString(),
      'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
    );

    final openAiBare = AiStudyService.resolveRequestTarget(
      'https://api.openai.com',
      'gpt-4o-mini',
    );
    expect(openAiBare.isGemini, isFalse);
    expect(
      openAiBare.uri.toString(),
      'https://api.openai.com/v1/chat/completions',
    );

    final openAiFull = AiStudyService.resolveRequestTarget(
      'https://api.openai.com/v1/chat/completions',
      'gpt-4o-mini',
    );
    expect(openAiFull.isGemini, isFalse);
    expect(
      openAiFull.uri.toString(),
      'https://api.openai.com/v1/chat/completions',
    );

    final openRouter = AiStudyService.resolveRequestTarget(
      'https://openrouter.ai/api/v1/chat/completions',
      'meta-llama/llama-3.1-8b-instruct:free',
    );
    expect(openRouter.isGemini, isFalse);
    expect(
      openRouter.uri.toString(),
      'https://openrouter.ai/api/v1/chat/completions',
    );

    final local = AiStudyService.resolveRequestTarget(
      'http://127.0.0.1:11434',
      'llama3.2',
    );
    expect(local.isGemini, isFalse);
    expect(
      local.uri.toString(),
      'http://127.0.0.1:11434/chat/completions',
    );
  });

  test(
    'study helper sends Content-Length, avoids duplicate path, and parses content parts',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      String? receivedPath;
      int? contentLength;
      String? acceptHeader;
      String? receivedBody;
      server.listen((request) async {
        receivedPath = request.uri.path;
        contentLength = request.contentLength;
        acceptHeader = request.headers.value(HttpHeaders.acceptHeader);
        receivedBody = await utf8.decoder.bind(request).join();
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': [
                    {'type': 'text', 'text': 'Key point 1'},
                    {'type': 'text', 'text': 'Key point 2'},
                  ],
                },
              },
            ],
          }),
        );
        await request.response.close();
      });
      try {
        final answer = await AiStudyService.askStudyHelper(
          settings: AppSettings(
            aiEndpoint: 'http://127.0.0.1:${server.port}/v1/chat/completions',
            aiModel: 'local-model',
          ),
          pageContextText: 'မှတ်စုများ (Notes)',
          prompt: 'Summarize',
        );
        expect(receivedPath, '/v1/chat/completions');
        expect(acceptHeader, 'application/json');
        expect(contentLength, greaterThan(0));
        expect(contentLength, utf8.encode(receivedBody!).length);
        expect(answer, 'Key point 1\nKey point 2');
      } finally {
        await server.close(force: true);
      }
    },
  );

  test(
    'study helper surfaces HTTP 200 error objects and non-stop finish reasons',
    () async {
      var mode = 'error';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        if (mode == 'error') {
          request.response.write(
            jsonEncode({
              'error': {'message': 'bad model'},
            }),
          );
        } else {
          request.response.write(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': 'length',
                  'message': {'content': null},
                },
              ],
            }),
          );
        }
        await request.response.close();
      });
      try {
        final settings = AppSettings(
          aiEndpoint: 'http://127.0.0.1:${server.port}/v1',
          aiModel: 'local-model',
        );
        await expectLater(
          AiStudyService.askStudyHelper(
            settings: settings,
            pageContextText: 'Notes',
            prompt: 'Summarize',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('returned an error'),
            ),
          ),
        );
        mode = 'length';
        await expectLater(
          AiStudyService.askStudyHelper(
            settings: settings,
            pageContextText: 'Notes',
            prompt: 'Summarize',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('length'),
            ),
          ),
        );
      } finally {
        await server.close(force: true);
      }
    },
  );

  test('describeError provides clear actionable messages without leaking keys', () {
    expect(
      AiStudyService.describeError(const HttpException('API error (401)')),
      contains('API key'),
    );
    expect(
      AiStudyService.describeError(const HttpException('API error (404)')),
      contains('endpoint URL and model name'),
    );
    expect(
      AiStudyService.describeError(const HttpException('API error (429)')),
      contains('quota'),
    );
    expect(
      AiStudyService.describeError(const HttpException('API error (301)')),
      contains('redirected'),
    );
    expect(
      AiStudyService.describeError(const HttpException('API error (503)')),
      contains('unavailable'),
    );
    expect(
      AiStudyService.describeError(TimeoutException('timeout')),
      contains('timed out'),
    );
    expect(
      AiStudyService.describeError(const HandshakeException('tls')),
      contains('TLS/SSL'),
    );
    expect(
      AiStudyService.describeError(const SocketException('offline')),
      contains('Network error'),
    );
    expect(
      AiStudyService.describeError(const FormatException('bad json')),
      contains('provider response'),
    );
    expect(
      AiStudyService.describeError(StateError('The provider returned no text (SAFETY).')),
      'The provider returned no text (SAFETY).',
    );
  });
}
