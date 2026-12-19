/// Small formatting helpers for sizes, speeds and durations.
library;

String bytes(num? n) {
  if (n == null || n <= 0) return '';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = n.toDouble();
  var u = 0;
  while (v >= 1000 && u < units.length - 1) {
    v /= 1000;
    u++;
  }
  final digits = v >= 100 || u == 0 ? 0 : 1;
  return '${v.toStringAsFixed(digits)} ${units[u]}';
}

String speed(num bps) => bps <= 0 ? '' : '${bytes(bps)}/s';

String duration(double? seconds) {
  if (seconds == null || seconds <= 0) return '';
  final s = seconds.round();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  final ss = sec.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

String eta(int done, int total, double bps) {
  if (bps <= 0 || total <= 0 || done >= total) return '';
  final s = (total - done) / bps;
  if (s < 60) return '${s.ceil()}s left';
  if (s < 3600) return '${(s / 60).ceil()} min left';
  return '${(s / 3600).toStringAsFixed(1)} h left';
}
