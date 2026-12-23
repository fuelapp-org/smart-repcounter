import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../utils/constants.dart';

/// Singolo evento di errore rilevato in un preciso istante del video.
class VideoErrorEvent {
  const VideoErrorEvent({
    required this.timeSec,
    required this.error,
  });

  final double timeSec;
  final String error;

  String get formattedTimestamp {
    final totalSecs = timeSec.round().clamp(0, 86400);
    final m = totalSecs ~/ 60;
    final s = (totalSecs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String get displayLabel => switch (error.trim().toLowerCase()) {
        'excessive_forward_lean' => 'Schiena troppo inclinata',
        'shallow_squat' => 'Squat poco profondo',
        'knee_valgus' => 'Ginocchia chiuse',
        'hip_alignment' => 'Fianchi non allineati',
        'shallow_pushup' => 'Discesa incompleta',
        'elbow_swing' => 'Gomito instabile',
        'incomplete_rom' => 'Movimento incompleto',
        'partial_extension' => 'Estensione parziale',
        'back_curve' => 'Schiena curva',
        'depth' => 'Profondità insufficiente',
        'form_error' => 'Errore postura',
        final other => other,
      };

  factory VideoErrorEvent.fromJson(Map<String, dynamic> json) {
    return VideoErrorEvent(
      timeSec: ((json['time_sec'] as num?) ?? 0).toDouble(),
      error: (json['error'] as String?) ?? 'form_error',
    );
  }
}

/// Risultato restituito da `POST /api/analyze-video`.
class VideoAnalysisResult {
  const VideoAnalysisResult({
    required this.saved,
    required this.processingTimeSec,
    required this.framesAnalyzed,
    required this.summary,
    required this.errorEvents,
    required this.totalRoundtripSec,
    this.sessionId,
    this.detail,
  });

  final bool saved;
  final String? sessionId;
  final double processingTimeSec;
  final int framesAnalyzed;
  final Map<String, dynamic> summary;
  final List<VideoErrorEvent> errorEvents;
  final double totalRoundtripSec;
  final String? detail;

  String get exercise => (summary['exercise'] as String?) ?? '';
  int get reps => ((summary['reps'] as num?) ?? 0).toInt();
  int get errors => ((summary['errors'] as num?) ?? 0).toInt();
  int get cleanReps => (reps - errors).clamp(0, reps);
  double get formAccuracy {
    if (reps <= 0) return errors == 0 ? 100.0 : 0.0;
    return (cleanReps / reps) * 100.0;
  }

  double get avgInferenceMs =>
      ((summary['avg_inference_ms'] as num?) ?? 0).toDouble();
  int get durationSec => ((summary['duration_sec'] as num?) ?? 0).toInt();
  String get target => (summary['target'] as String?) ?? 'edge';

  factory VideoAnalysisResult.fromJson(
    Map<String, dynamic> json, {
    required double totalRoundtripSec,
  }) {
    final rawSummary = json['summary'];
    final rawEvents = json['error_events'] as List<dynamic>? ?? const [];

    return VideoAnalysisResult(
      saved: (json['saved'] as bool?) ?? false,
      sessionId: json['session_id'] as String?,
      processingTimeSec:
          ((json['processing_time_sec'] as num?) ?? 0).toDouble(),
      framesAnalyzed: ((json['frames_analyzed'] as num?) ?? 0).toInt(),
      summary: rawSummary is Map<String, dynamic>
          ? rawSummary
          : const <String, dynamic>{},
      errorEvents: rawEvents
          .whereType<Map<String, dynamic>>()
          .map(VideoErrorEvent.fromJson)
          .toList(growable: false),
      totalRoundtripSec: totalRoundtripSec,
      detail: json['detail'] as String?,
    );
  }
}

/// Servizio HTTP multipart per inviare un video a `POST /api/analyze-video`.
class VideoAnalysisService {
  /// Deriva la base HTTP (`http(s)://host:port`) da un URL WebSocket o HTTP.
  static String httpBaseUrlFromWsUrl(String wsOrHttpUrl) {
    final uri = AppConstants.normalizeWsUri(wsOrHttpUrl);
    final httpScheme = uri.scheme == 'wss' ? 'https' : 'http';
    final hasExplicitPort = uri.hasPort &&
        !((httpScheme == 'http' && uri.port == 80) ||
            (httpScheme == 'https' && uri.port == 443));
    return hasExplicitPort
        ? '$httpScheme://${uri.host}:${uri.port}'
        : '$httpScheme://${uri.host}';
  }

  Future<VideoAnalysisResult> analyzeVideo({
    required File videoFile,
    required String exercise,
    required String baseUrl,
    required String target,
  }) async {
    String? token;
    if (Firebase.apps.isNotEmpty) {
      token = await FirebaseAuth.instance.currentUser?.getIdToken();
    }
    if (token == null || token.isEmpty) {
      throw Exception('Utente non autenticato: effettua di nuovo il login.');
    }

    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final endpoint = Uri.parse('$cleanBase/api/analyze-video');
    final fileSizeKb = (await videoFile.length()) / 1024.0;
    debugPrint(
      '[VIDEO ->] POST $endpoint exercise=$exercise target=$target '
      'file_kb=${fileSizeKb.toStringAsFixed(1)} token_len=${token.length}',
    );

    final request = http.MultipartRequest('POST', endpoint)
      ..headers['Authorization'] = 'Bearer $token'
      ..fields['exercise'] = exercise
      ..fields['target'] = target
      ..files.add(
        await http.MultipartFile.fromPath('file', videoFile.path),
      );

    final stopwatch = Stopwatch()..start();
    final streamedResponse = await request.send().timeout(
          const Duration(minutes: 3),
        );
    final responseBody = await streamedResponse.stream.bytesToString();
    stopwatch.stop();
    final roundtripSec = stopwatch.elapsedMilliseconds / 1000.0;

    debugPrint(
      '[VIDEO <-] HTTP ${streamedResponse.statusCode} '
      'roundtrip=${roundtripSec.toStringAsFixed(2)}s body=$responseBody',
    );

    if (streamedResponse.statusCode < 200 ||
        streamedResponse.statusCode >= 300) {
      String message = 'Errore server (HTTP ${streamedResponse.statusCode}).';
      try {
        final decoded = jsonDecode(responseBody);
        if (decoded is Map<String, dynamic> && decoded['detail'] != null) {
          message = decoded['detail'].toString();
        }
      } catch (_) {}
      throw Exception(message);
    }

    final decoded = jsonDecode(responseBody) as Map<String, dynamic>;
    return VideoAnalysisResult.fromJson(
      decoded,
      totalRoundtripSec: roundtripSec,
    );
  }
}
