import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'engine.dart';
import 'recipe.dart';

/// Parts of a YouTube video that viewers marked as sponsors, from the free
/// SponsorBlock list. Only the first four characters of the video id's hash
/// are sent, so the service never learns which video it is.
Future<List<Span>> sponsorSpans(
  Engine engine,
  String videoId,
  Set<String> kinds,
) async {
  if (kinds.isEmpty) return const [];
  final prefix = sha256
      .convert(utf8.encode(videoId))
      .toString()
      .substring(0, 4);
  final cats = Uri.encodeQueryComponent(jsonEncode(kinds.toList()));
  try {
    final body = await engine.get(
      'https://sponsor.ajay.app/api/skipSegments/$prefix?categories=$cats&actionType=skip',
    );
    return parseSponsors(utf8.decode(body), videoId);
  } catch (_) {
    // Nothing marked (the service answers 404), or it can't be reached.
    return const [];
  }
}

List<Span> parseSponsors(String body, String videoId) => [
  for (final v in (jsonDecode(body) as List).cast<Map>())
    if (v['videoID'] == videoId)
      for (final s in (v['segments'] as List).cast<Map>())
        Span(
          ((s['segment'] as List)[0] as num).toDouble(),
          ((s['segment'] as List)[1] as num).toDouble(),
        ),
];
