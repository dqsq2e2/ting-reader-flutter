import 'dart:convert';
import 'dart:math' as math;

import 'caption_models.dart';

/// Pure-Dart sentence assembly, overlap deduplication, punctuation alignment,
/// multilingual word-boundary handling (CJK + SentencePiece Latin/EN/JA/KO),
/// pause / speaker-turn paragraphing, and playback synchronization timeline.
class CaptionTimeline {
  CaptionTimeline({
    List<CaptionCue> cues = const <CaptionCue>[],
  }) : _cues = List<CaptionCue>.from(cues);

  static const String _hardEndPunctuation = '。！？!?….';
  static const String _softPunctuation = '，；,;、：:';
  static const String _allTrailingPunctuation = '。！？!?….，；,;、：:';
  static final RegExp _specialTagPattern = RegExp(r'<\|[^|]+\|>');
  static final RegExp _singleByteTokenPattern =
      RegExp(r'^<0[xX]([0-9A-Fa-f]{2})>$');
  static final RegExp _inlineByteRunPattern =
      RegExp(r'(?:<0[xX][0-9A-Fa-f]{2}>)+');

  /// Decodes any contiguous `<0xHH>` UTF-8 byte-fallback runs inside [input].
  static String decodeByteFallbackHex(String input) {
    if (!input.contains('<0x') && !input.contains('<0X')) return input;
    return input.replaceAllMapped(_inlineByteRunPattern, (match) {
      final chunk = match.group(0)!;
      final bytes = <int>[];
      for (var i = 0; i + 6 <= chunk.length; i += 6) {
        final val = int.tryParse(chunk.substring(i + 3, i + 5), radix: 16);
        if (val != null) bytes.add(val);
      }
      if (bytes.isEmpty) return '';
      return utf8.decode(bytes, allowMalformed: true).replaceAll('\uFFFD', '');
    });
  }

  static int _utf8ExpectedLength(int leadByte) {
    if ((leadByte & 0x80) == 0) return 1;
    if ((leadByte & 0xE0) == 0xC0) return 2;
    if ((leadByte & 0xF0) == 0xE0) return 3;
    if ((leadByte & 0xF8) == 0xF0) return 4;
    return 1;
  }

  static bool _isPurePunctuation(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    for (var i = 0; i < trimmed.length; i++) {
      if (!_allTrailingPunctuation.contains(trimmed[i])) return false;
    }
    return true;
  }

  final List<CaptionCue> _cues;

  List<CaptionCue> get cues => List<CaptionCue>.unmodifiable(_cues);

  bool get isEmpty => _cues.isEmpty;

  /// Groups reading sentences into natural article paragraphs.
  List<CaptionParagraph> get paragraphs => groupIntoParagraphs(_cues);

  void clear() => _cues.clear();

  void replaceAll(List<CaptionCue> next) {
    _cues
      ..clear()
      ..addAll(next);
  }

  /// Merges a newly transcribed window into the timeline while avoiding
  /// duplicate text in overlap regions and maintaining chronological order.
  void mergeWindowCues(
    List<CaptionCue> incoming, {
    required double windowStartSeconds,
    required double windowEndSeconds,
  }) {
    if (incoming.isEmpty) return;

    final keptBefore = <CaptionCue>[];
    final keptAfter = <CaptionCue>[];
    for (final cue in _cues) {
      if (cue.endSeconds <= windowStartSeconds + 0.15 && !cue.isProvisional) {
        keptBefore.add(cue);
      } else if (cue.startSeconds >= windowEndSeconds - 0.15 ||
          (!cue.isProvisional &&
              cue.startSeconds >= windowStartSeconds + 0.5 &&
              cue.endSeconds > windowEndSeconds + 0.25)) {
        keptAfter.add(cue);
      } else if (cue.startSeconds < windowStartSeconds - 0.4 &&
          !cue.isProvisional) {
        keptBefore.add(cue);
      }
    }

    final filteredIncoming = <CaptionCue>[];
    final cutoffTime = keptBefore.isEmpty ? -1.0 : keptBefore.last.endSeconds;
    final lastKeptText = keptBefore.isEmpty ? '' : keptBefore.last.text;

    for (final cue in incoming) {
      if (cue.text.trim().isEmpty) continue;
      if (cutoffTime >= 0 && cue.endSeconds <= cutoffTime + 0.18) {
        continue;
      }
      var adjusted = cue;
      if (cutoffTime >= 0 && cue.startSeconds < cutoffTime + 0.25) {
        final trimmed = stripLeadingTextOverlap(lastKeptText, cue.text);
        if (trimmed.isEmpty) continue;
        adjusted = cue.copyWith(
          text: trimmed,
          startSeconds: math.max(cue.startSeconds, cutoffTime + 0.02),
        );
      }
      if (keptAfter.isNotEmpty &&
          adjusted.startSeconds >= keptAfter.first.startSeconds - 0.15) {
        continue;
      }
      filteredIncoming.add(adjusted);
    }

    final merged = <CaptionCue>[
      ...keptBefore,
      ...filteredIncoming,
      ...keptAfter,
    ]..sort((a, b) => a.startSeconds.compareTo(b.startSeconds));

    _cues
      ..clear()
      ..addAll([
        for (var i = 0; i < merged.length; i++) merged[i].copyWith(id: i),
      ]);
  }

  /// Returns the index of the active reading sentence for [positionSeconds],
  /// or `-1` when no cue covers or precedes that position closely.
  int activeCueIndexAt(double positionSeconds) {
    if (_cues.isEmpty) return -1;
    final probe = positionSeconds + 0.08;
    var low = 0;
    var high = _cues.length - 1;
    var candidate = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (_cues[mid].startSeconds <= probe) {
        candidate = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    if (candidate < 0) {
      if ((_cues.first.startSeconds - positionSeconds).abs() <= 1.2) {
        return 0;
      }
      return -1;
    }
    final cue = _cues[candidate];
    if (positionSeconds <= cue.endSeconds + 1.8) {
      return candidate;
    }
    if (candidate + 1 < _cues.length &&
        positionSeconds >= _cues[candidate + 1].startSeconds - 0.4) {
      return candidate + 1;
    }
    if (positionSeconds - cue.endSeconds <= 6.0) {
      return candidate;
    }
    return -1;
  }

  /// Groups flat reading sentences into visual article paragraphs using
  /// visual width units so both CJK and English paragraphs read naturally.
  static List<CaptionParagraph> groupIntoParagraphs(List<CaptionCue> cues) {
    if (cues.isEmpty) return const <CaptionParagraph>[];
    final paragraphs = <CaptionParagraph>[];
    var current = <CaptionCue>[];
    var widthUnits = 0;

    for (var i = 0; i < cues.length; i++) {
      final cue = cues[i];
      final shouldBreak = current.isNotEmpty &&
          (cue.isParagraphStart ||
              (widthUnits >= 136 &&
                  _endsWithHardPunctuation(current.last.text)) ||
              widthUnits >= 220);
      if (shouldBreak) {
        paragraphs.add(CaptionParagraph(
          index: paragraphs.length,
          cues: List<CaptionCue>.unmodifiable(current),
        ));
        current = <CaptionCue>[];
        widthUnits = 0;
      }
      current.add(cue);
      widthUnits += _visualWidthUnits(cue.text);
    }
    if (current.isNotEmpty) {
      paragraphs.add(CaptionParagraph(
        index: paragraphs.length,
        cues: List<CaptionCue>.unmodifiable(current),
      ));
    }
    return paragraphs;
  }

  /// Returns true when a paragraph is primarily CJK (should use full-width
  /// two-character first-line indent) vs Latin/English (flush left).
  static bool isCjkParagraph(CaptionParagraph paragraph) {
    var cjk = 0;
    var latin = 0;
    for (final cue in paragraph.cues) {
      for (final rune in cue.text.runes) {
        if (_isCjkRune(rune)) {
          cjk++;
        } else if (_isAsciiLetterOrDigit(rune)) {
          latin++;
        }
      }
    }
    return cjk > 0 && cjk * 3 >= latin;
  }

  /// Builds reading sentences for one decoded window by combining:
  /// 1) Token stream + timestamps (Zipformer or SenseVoice SentencePiece),
  /// 2) Punctuated text (CT-Transformer or SenseVoice built-in ITN),
  /// 3) Speech pauses & speaker turns (pyannote + CAMPPlus).
  static List<CaptionCue> buildCuesForWindow({
    required List<CaptionToken> tokens,
    required String punctuatedText,
    required List<VoiceTurnSegment> voiceTurns,
    required bool reachedAudioEnd,
    double pauseBreakSeconds = 0.72,
    double paragraphPauseSeconds = 1.45,
    int softWrapUnits = 52,
  }) {
    final cleanedPunctuated = decodeByteFallbackHex(
      punctuatedText.replaceAll(_specialTagPattern, ''),
    ).trim();

    final normalized = <_NormalizedToken>[];
    var hasSentencePieceMarkers = false;
    final pendingBytes = <int>[];
    var pendingTimestamp = 0.0;
    var pendingStartsNewWord = false;
    var pendingExpectedLen = 0;
    var nextStartsNewWord = false;

    void flushPendingBytes() {
      if (pendingBytes.isEmpty) return;
      final decoded = utf8
          .decode(pendingBytes, allowMalformed: true)
          .replaceAll('\uFFFD', '');
      final ts = pendingTimestamp;
      final startsWord = pendingStartsNewWord;
      pendingBytes.clear();
      pendingExpectedLen = 0;
      pendingStartsNewWord = false;
      if (decoded.isEmpty) return;
      final trimmed = decoded.trim();
      if (trimmed.isEmpty) {
        nextStartsNewWord = true;
        return;
      }
      normalized.add(_NormalizedToken(
        text: trimmed,
        timestampSeconds: ts,
        startsNewWord: startsWord,
      ));
    }

    for (final token in tokens) {
      final raw = token.text.replaceAll(_specialTagPattern, '');
      if (raw.trim().isEmpty) continue;
      final spBoundary =
          raw.startsWith('\u2581') || raw.startsWith(' ') || nextStartsNewWord;
      if (raw.contains('\u2581')) hasSentencePieceMarkers = true;
      final piece = raw.replaceAll('\u2581', '').trim();
      if (piece.isEmpty) continue;

      final byteMatch = _singleByteTokenPattern.firstMatch(piece);
      if (byteMatch != null) {
        final byteVal = int.parse(byteMatch.group(1)!, radix: 16);
        final isContinuation = (byteVal & 0xC0) == 0x80;
        if (pendingBytes.isEmpty) {
          nextStartsNewWord = false;
          pendingTimestamp = token.timestampSeconds;
          pendingStartsNewWord = spBoundary;
          pendingExpectedLen = _utf8ExpectedLength(byteVal);
          pendingBytes.add(byteVal);
        } else if (isContinuation && pendingBytes.length < pendingExpectedLen) {
          pendingBytes.add(byteVal);
        } else {
          flushPendingBytes();
          nextStartsNewWord = false;
          pendingTimestamp = token.timestampSeconds;
          pendingStartsNewWord = spBoundary;
          pendingExpectedLen = _utf8ExpectedLength(byteVal);
          pendingBytes.add(byteVal);
        }
        if (pendingBytes.length >= pendingExpectedLen) {
          flushPendingBytes();
        }
        continue;
      }

      flushPendingBytes();
      final effectiveStartsNewWord = spBoundary || nextStartsNewWord;
      nextStartsNewWord = false;
      final decodedPiece = decodeByteFallbackHex(piece).trim();
      if (decodedPiece.isEmpty) continue;
      normalized.add(_NormalizedToken(
        text: decodedPiece,
        timestampSeconds: token.timestampSeconds,
        startsNewWord: effectiveStartsNewWord,
      ));
    }
    flushPendingBytes();

    // Fallback when a model returns punctuated text without per-token timestamps.
    if (normalized.isEmpty) {
      if (cleanedPunctuated.isEmpty) return const <CaptionCue>[];
      final text = reachedAudioEnd
          ? cleanedPunctuated
          : stripTrailingPunctuation(cleanedPunctuated);
      if (text.isEmpty) return const <CaptionCue>[];
      final start = voiceTurns.isNotEmpty ? voiceTurns.first.startSeconds : 0.0;
      final end =
          voiceTurns.isNotEmpty ? voiceTurns.last.endSeconds : start + 2.0;
      return <CaptionCue>[
        CaptionCue(
          id: 0,
          startSeconds: start,
          endSeconds: math.max(start + 0.5, end),
          text: text,
          isParagraphStart: true,
          isProvisional: !reachedAudioEnd,
        ),
      ];
    }

    var aligned = _alignPunctuationToTokens(normalized, cleanedPunctuated);

    // Strip trailing punctuation on incomplete windows so mid-sentence cuts
    // wait for the next overlapping window.
    if (!reachedAudioEnd && aligned.isNotEmpty) {
      final last = aligned.last;
      final stripped = stripTrailingPunctuation(last.trailingPunctuation);
      if (stripped != last.trailingPunctuation) {
        aligned[aligned.length - 1] = _PunctuatedToken(
          text: last.text,
          timestampSeconds: last.timestampSeconds,
          startsNewWord: last.startsNewWord,
          trailingPunctuation: stripped,
        );
      } else {
        // Also strip trailing sentence punctuation baked directly into the last token.
        final strippedText = stripTrailingPunctuation(last.text);
        if (strippedText != last.text && strippedText.isNotEmpty) {
          aligned[aligned.length - 1] = _PunctuatedToken(
            text: strippedText,
            timestampSeconds: last.timestampSeconds,
            startsNewWord: last.startsNewWord,
            trailingPunctuation: last.trailingPunctuation,
          );
        }
      }
    }

    final speakerChanges = _extractSpeakerChangeTimes(voiceTurns);
    final speechGaps = _extractVoiceGapTimes(voiceTurns, minGapSeconds: 0.65);

    final cues = <CaptionCue>[];
    final buf = StringBuffer();
    double? cueStart;
    var cueEnd = aligned.first.timestampSeconds;
    var nextCueIsParagraphStart = true;

    void flushCue({required bool isProvisional}) {
      final text = buf.toString().trim();
      if (text.isEmpty || cueStart == null) {
        buf.clear();
        cueStart = null;
        return;
      }
      final end = math.max(cueStart! + 0.35, cueEnd + 0.25);
      cues.add(CaptionCue(
        id: cues.length,
        startSeconds: cueStart!,
        endSeconds: end,
        text: text,
        isParagraphStart: nextCueIsParagraphStart,
        isProvisional: isProvisional,
      ));
      buf.clear();
      cueStart = null;
      nextCueIsParagraphStart = false;
    }

    for (var i = 0; i < aligned.length; i++) {
      final current = aligned[i];
      if (i > 0) {
        final prev = aligned[i - 1];
        final tokenGap = current.timestampSeconds - prev.timestampSeconds;
        final speakerTurn = _hasEventBetween(
          speakerChanges,
          prev.timestampSeconds - 0.15,
          current.timestampSeconds + 0.15,
        );
        final longVoiceGap = _hasEventBetween(
          speechGaps,
          prev.timestampSeconds - 0.10,
          current.timestampSeconds + 0.10,
        );

        final currentUnits = _visualWidthUnits(buf.toString());
        if (speakerTurn && currentUnits >= 4) {
          flushCue(isProvisional: false);
          nextCueIsParagraphStart = true;
        } else if ((tokenGap >= paragraphPauseSeconds ||
                (longVoiceGap && tokenGap >= 0.95)) &&
            currentUnits >= 4) {
          flushCue(isProvisional: false);
          nextCueIsParagraphStart = true;
        } else if (tokenGap >= pauseBreakSeconds && currentUnits >= 12) {
          flushCue(isProvisional: false);
        }
      }

      cueStart ??= current.timestampSeconds;
      cueEnd = current.timestampSeconds;

      final existing = buf.toString();
      if (existing.isNotEmpty) {
        final needSpace = hasSentencePieceMarkers
            ? (current.startsNewWord &&
                _canInsertWordSpace(existing, current.text))
            : _needsAsciiSpace(existing, current.text);
        if (needSpace) {
          buf.write(' ');
        }
      }
      buf.write(current.text);
      if (current.trailingPunctuation.isNotEmpty) {
        buf.write(current.trailingPunctuation);
      }

      final combinedTail = current.trailingPunctuation.isNotEmpty
          ? current.trailingPunctuation
          : current.text;
      final unitsNow = _visualWidthUnits(buf.toString());
      final hasHardBreak = _endsWithHardPunctuation(combinedTail);
      final hasSoftBreak = _endsWithSoftPunctuation(combinedTail);

      if (hasHardBreak) {
        flushCue(isProvisional: false);
      } else if (hasSoftBreak && unitsNow >= softWrapUnits) {
        flushCue(isProvisional: false);
      } else if (unitsNow >= 88) {
        flushCue(isProvisional: false);
      }
    }

    if (buf.isNotEmpty) {
      flushCue(isProvisional: !reachedAudioEnd);
    }

    return cues;
  }

  static List<_PunctuatedToken> _alignPunctuationToTokens(
    List<_NormalizedToken> tokens,
    String punctuatedText,
  ) {
    final result = <_PunctuatedToken>[
      for (final token in tokens)
        _PunctuatedToken(
          text: token.text,
          timestampSeconds: token.timestampSeconds,
          startsNewWord: token.startsNewWord,
        ),
    ];
    final pText = punctuatedText.trim();
    if (pText.isEmpty || result.isEmpty) return result;

    final pRunes = pText.runes.toList(growable: false);
    var pIdx = 0;

    final droppedIndices = <int>{};
    for (var tIdx = 0; tIdx < result.length && pIdx < pRunes.length; tIdx++) {
      final tokenRunes = result[tIdx]
          .text
          .runes
          .where((r) => !_isWhitespaceRune(r))
          .toList(growable: false);
      if (tokenRunes.isEmpty) continue;

      while (pIdx < pRunes.length && _isWhitespaceRune(pRunes[pIdx])) {
        pIdx++;
      }

      var matched = true;
      var scan = pIdx;
      final matchedChars = StringBuffer();
      for (final rune in tokenRunes) {
        while (scan < pRunes.length && _isWhitespaceRune(pRunes[scan])) {
          scan++;
        }
        if (scan >= pRunes.length) {
          matched = false;
          break;
        }
        final a = String.fromCharCode(rune).toLowerCase();
        final b = String.fromCharCode(pRunes[scan]).toLowerCase();
        if (a != b) {
          var found = -1;
          for (var look = scan + 1;
              look < math.min(pRunes.length, scan + 4);
              look++) {
            if (String.fromCharCode(pRunes[look]).toLowerCase() == a) {
              found = look;
              break;
            }
          }
          if (found < 0) {
            matched = false;
            break;
          }
          scan = found;
        }
        // Preserve capitalization from punctuatedText (important for English ITN).
        matchedChars.writeCharCode(pRunes[scan]);
        scan++;
      }

      if (!matched) {
        if (tIdx > 0 &&
            _isPurePunctuation(result[tIdx].text) &&
            result[tIdx - 1].trailingPunctuation.contains(result[tIdx].text)) {
          droppedIndices.add(tIdx);
        }
        continue;
      }
      pIdx = scan;

      final punctBuf = StringBuffer();
      while (pIdx < pRunes.length) {
        final ch = String.fromCharCode(pRunes[pIdx]);
        if (_isWhitespaceRune(pRunes[pIdx])) {
          pIdx++;
          break;
        }
        // Avoid treating decimal point (e.g. "3.14") as sentence-ending period.
        if (ch == '.' &&
            pIdx + 1 < pRunes.length &&
            _isAsciiLetterOrDigit(pRunes[pIdx + 1])) {
          break;
        }
        if (_allTrailingPunctuation.contains(ch)) {
          punctBuf.write(ch);
          pIdx++;
        } else {
          break;
        }
      }

      final displayText =
          matchedChars.isNotEmpty ? matchedChars.toString() : result[tIdx].text;
      result[tIdx] = _PunctuatedToken(
        text: displayText,
        timestampSeconds: result[tIdx].timestampSeconds,
        startsNewWord: result[tIdx].startsNewWord,
        trailingPunctuation: punctBuf.toString(),
      );
    }

    if (droppedIndices.isEmpty) return result;
    return <_PunctuatedToken>[
      for (var i = 0; i < result.length; i++)
        if (!droppedIndices.contains(i)) result[i],
    ];
  }

  /// Strips trailing punctuation inserted at an incomplete window boundary.
  static String stripTrailingPunctuation(String input) {
    var end = input.length;
    while (end > 0 && _allTrailingPunctuation.contains(input[end - 1])) {
      end--;
    }
    return input.substring(0, end);
  }

  /// Removes a duplicated text prefix when adjacent overlapping windows share
  /// the end of the previous sentence and start of the new sentence.
  static String stripLeadingTextOverlap(String previousText, String nextText) {
    final prevClean = _stripPunctuationAndSpaces(previousText);
    final nextClean = _stripPunctuationAndSpaces(nextText);
    if (prevClean.isEmpty || nextClean.isEmpty) return nextText;

    final maxCheck = math.min(prevClean.length, nextClean.length);
    var bestOverlap = 0;
    for (var len = maxCheck; len >= 2; len--) {
      if (prevClean.endsWith(nextClean.substring(0, len))) {
        bestOverlap = len;
        break;
      }
    }
    if (bestOverlap == 0) return nextText;
    if (bestOverlap >= nextClean.length) return '';

    var consumed = 0;
    var cutIndex = 0;
    while (cutIndex < nextText.length && consumed < bestOverlap) {
      final ch = nextText[cutIndex];
      if (!_allTrailingPunctuation.contains(ch) && ch.trim().isNotEmpty) {
        consumed++;
      }
      cutIndex++;
    }
    while (cutIndex < nextText.length &&
        (_allTrailingPunctuation.contains(nextText[cutIndex]) ||
            nextText[cutIndex].trim().isEmpty)) {
      cutIndex++;
    }
    return nextText.substring(cutIndex).trim();
  }

  static List<double> _extractSpeakerChangeTimes(
    List<VoiceTurnSegment> turns,
  ) {
    if (turns.length < 2) return const <double>[];
    final sorted = List<VoiceTurnSegment>.from(turns)
      ..sort((a, b) => a.startSeconds.compareTo(b.startSeconds));
    final changes = <double>[];
    for (var i = 1; i < sorted.length; i++) {
      if (sorted[i].speakerId != sorted[i - 1].speakerId) {
        changes.add(sorted[i].startSeconds);
      }
    }
    return changes;
  }

  static List<double> _extractVoiceGapTimes(
    List<VoiceTurnSegment> turns, {
    required double minGapSeconds,
  }) {
    if (turns.length < 2) return const <double>[];
    final sorted = List<VoiceTurnSegment>.from(turns)
      ..sort((a, b) => a.startSeconds.compareTo(b.startSeconds));
    final gaps = <double>[];
    for (var i = 1; i < sorted.length; i++) {
      final gap = sorted[i].startSeconds - sorted[i - 1].endSeconds;
      if (gap >= minGapSeconds) {
        gaps.add((sorted[i - 1].endSeconds + sorted[i].startSeconds) / 2.0);
      }
    }
    return gaps;
  }

  static bool _hasEventBetween(
    List<double> events,
    double start,
    double end,
  ) {
    for (final t in events) {
      if (t >= start && t <= end) return true;
    }
    return false;
  }

  static bool _endsWithHardPunctuation(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    return _hardEndPunctuation.contains(trimmed[trimmed.length - 1]);
  }

  static bool _endsWithSoftPunctuation(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    return _softPunctuation.contains(trimmed[trimmed.length - 1]);
  }

  static bool _isWhitespaceRune(int rune) {
    return rune == 0x20 || rune == 0x09 || rune == 0x0A || rune == 0x0D;
  }

  static bool _isAsciiLetterOrDigit(int code) {
    return (code >= 48 && code <= 57) ||
        (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122);
  }

  static bool _isCjkRune(int rune) {
    return (rune >= 0x4E00 && rune <= 0x9FFF) ||
        (rune >= 0x3400 && rune <= 0x4DBF) ||
        (rune >= 0x3040 && rune <= 0x30FF) ||
        (rune >= 0xAC00 && rune <= 0xD7AF);
  }

  static int _visualWidthUnits(String text) {
    var units = 0;
    for (final rune in text.runes) {
      units += _isCjkRune(rune) ? 2 : 1;
    }
    return units;
  }

  static bool _canInsertWordSpace(String existing, String next) {
    if (existing.isEmpty || next.isEmpty) return false;
    final lastRune = existing.runes.last;
    final nextRune = next.runes.first;
    if (_isWhitespaceRune(lastRune)) return false;
    // Don't put spaces before punctuation or between consecutive CJK characters.
    if (_allTrailingPunctuation.contains(next[0])) return false;
    if (_isCjkRune(lastRune) && _isCjkRune(nextRune)) return false;
    return true;
  }

  static bool _needsAsciiSpace(String existing, String next) {
    if (existing.isEmpty || next.isEmpty) return false;
    final lastCode = existing.codeUnitAt(existing.length - 1);
    final nextCode = next.codeUnitAt(0);
    return _isAsciiLetterOrDigit(lastCode) && _isAsciiLetterOrDigit(nextCode);
  }

  static String _stripPunctuationAndSpaces(String text) {
    final buf = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch.trim().isEmpty || _allTrailingPunctuation.contains(ch)) continue;
      buf.write(ch.toLowerCase());
    }
    return buf.toString();
  }
}

class _NormalizedToken {
  const _NormalizedToken({
    required this.text,
    required this.timestampSeconds,
    required this.startsNewWord,
  });

  final String text;
  final double timestampSeconds;
  final bool startsNewWord;
}

class _PunctuatedToken {
  const _PunctuatedToken({
    required this.text,
    required this.timestampSeconds,
    required this.startsNewWord,
    this.trailingPunctuation = '',
  });

  final String text;
  final double timestampSeconds;
  final bool startsNewWord;
  final String trailingPunctuation;
}

/// Closed audio time interval `[start, end]` (in chapter seconds) that has
/// already been transcribed for a chapter.
class CaptionTimeRange {
  const CaptionTimeRange({
    required this.start,
    required this.end,
  });

  final double start;
  final double end;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'start': start,
        'end': end,
      };

  factory CaptionTimeRange.fromJson(Map<String, dynamic> json) {
    final s = math.max(0.0, (json['start'] as num?)?.toDouble() ?? 0.0);
    final e = math.max(s, (json['end'] as num?)?.toDouble() ?? s);
    return CaptionTimeRange(start: s, end: e);
  }
}

/// Pure helpers for maintaining sorted, merged non-overlapping transcribed
/// time intervals for a chapter so jumping backwards or forwards never wipes
/// or re-transcribes already completed segments.
class CaptionCoverage {
  const CaptionCoverage._();

  static const double mergeGapSeconds = 0.75;

  /// Returns a new sorted list of merged intervals after adding `[start, end]`.
  static List<CaptionTimeRange> addRange(
    List<CaptionTimeRange> existing,
    double start,
    double end,
  ) {
    final safeStart = math.max(0.0, start);
    final safeEnd = math.max(safeStart, end);
    if (safeEnd <= safeStart) return List<CaptionTimeRange>.from(existing);
    final combined = <CaptionTimeRange>[
      ...existing,
      CaptionTimeRange(start: safeStart, end: safeEnd),
    ];
    return normalize(combined);
  }

  /// Sorts and merges overlapping or nearly-touching intervals.
  static List<CaptionTimeRange> normalize(List<CaptionTimeRange> ranges) {
    if (ranges.isEmpty) return const <CaptionTimeRange>[];
    final sorted = ranges
        .where((r) => r.end > r.start)
        .map((r) => CaptionTimeRange(
              start: math.max(0.0, r.start),
              end: math.max(math.max(0.0, r.start), r.end),
            ))
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    if (sorted.isEmpty) return const <CaptionTimeRange>[];

    final merged = <CaptionTimeRange>[sorted.first];
    for (var i = 1; i < sorted.length; i++) {
      final curr = sorted[i];
      final prev = merged.last;
      if (curr.start <= prev.end + mergeGapSeconds) {
        merged[merged.length - 1] = CaptionTimeRange(
          start: prev.start,
          end: math.max(prev.end, curr.end),
        );
      } else {
        merged.add(curr);
      }
    }
    return merged;
  }

  /// Returns the interval covering [position], or `null` if [position] falls
  /// inside an uncovered gap.
  static CaptionTimeRange? rangeCovering(
    List<CaptionTimeRange> ranges,
    double position, {
    double startTolerance = 2.0,
    double endTolerance = 1.5,
  }) {
    final pos = math.max(0.0, position);
    for (final r in ranges) {
      final minStart = r.start <= 2.0 ? 0.0 : r.start - startTolerance;
      if (pos >= minStart && pos <= r.end + endTolerance) {
        return r;
      }
    }
    return null;
  }

  /// Returns the start time of the earliest already-covered interval strictly
  /// after [cursor], or `null` if none exists.
  static double? nextRangeStartAfter(
    List<CaptionTimeRange> ranges,
    double cursor,
  ) {
    for (final r in ranges) {
      if (r.start > cursor + 0.5) {
        return r.start;
      }
    }
    return null;
  }

  /// Computes the next audio cursor (in chapter seconds) that needs
  /// transcription to cover `[playhead, horizon]`, or `null` if that entire
  /// lookahead span (or up to the end of the chapter) is already covered.
  static double? nextUncoveredCursor({
    required List<CaptionTimeRange> ranges,
    required double playhead,
    required double horizon,
    required double overlapSeconds,
    required bool reachedAudioTail,
    required double chapterDuration,
  }) {
    final safePos = math.max(0.0, playhead);
    final covering = rangeCovering(ranges, safePos);
    if (covering == null) {
      return math.max(0.0, safePos - 1.5);
    }

    final isTailRange = reachedAudioTail &&
        ranges.isNotEmpty &&
        identical(covering, ranges.last);
    final reachedDuration =
        chapterDuration > 0 && covering.end >= chapterDuration - 1.0;
    if (isTailRange || reachedDuration || covering.end >= horizon) {
      return null;
    }

    return math.max(covering.start, covering.end - overlapSeconds);
  }

  /// True when the chapter is continuously covered from the beginning (`<= 2s`)
  /// all the way to the end of the chapter audio.
  static bool isFullyCovered(
    List<CaptionTimeRange> ranges, {
    required bool reachedAudioTail,
  }) {
    return reachedAudioTail && ranges.length == 1 && ranges.first.start <= 2.0;
  }
}
