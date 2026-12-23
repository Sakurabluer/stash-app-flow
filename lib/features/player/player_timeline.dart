class PlayerTimeline {
  const PlayerTimeline._();

  static bool hasKnownSceneDuration(double sceneDurationSeconds) =>
      sceneDurationSeconds.isFinite && sceneDurationSeconds > 0;

  static Duration duration({
    required double sceneDurationSeconds,
    required Duration streamDuration,
  }) {
    if (hasKnownSceneDuration(sceneDurationSeconds)) {
      return Duration(milliseconds: (sceneDurationSeconds * 1000).round());
    }
    return streamDuration;
  }

  /// Resolves the total timeline length.
  ///
  /// Scene metadata wins when present. Without it, a stream whose reported
  /// duration is not longer than the server start offset is treated as the
  /// remaining part, so total = start + remaining. A stream longer than the
  /// offset is treated as a full timeline.
  static Duration resolvedDuration({
    required double sceneDurationSeconds,
    required Duration streamDuration,
    required Duration streamStart,
  }) {
    if (hasKnownSceneDuration(sceneDurationSeconds)) {
      return duration(
        sceneDurationSeconds: sceneDurationSeconds,
        streamDuration: streamDuration,
      );
    }
    if (streamDuration <= Duration.zero) return Duration.zero;
    if (streamStart > Duration.zero && streamDuration <= streamStart) {
      return streamDuration + streamStart;
    }
    return streamDuration;
  }

  static Duration position({
    required Duration streamPosition,
    required Duration streamStart,
    required Duration duration,
    bool durationKnown = true,
  }) {
    final raw = streamPosition.inMilliseconds + streamStart.inMilliseconds;
    if (raw < 0) return Duration.zero;
    if (!durationKnown || duration.inMilliseconds <= 0) {
      return Duration(milliseconds: raw);
    }
    return Duration(
      milliseconds: raw.clamp(0, duration.inMilliseconds).toInt(),
    );
  }
}
