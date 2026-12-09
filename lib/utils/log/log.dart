import 'dart:async';

import 'package:mangayomi/utils/log/logger.dart';

bool useLogger = false;

class Logger {
  static final StreamController<(LoggerLevel, String, DateTime)>
  _logStreamController =
      StreamController<(LoggerLevel, String, DateTime)>.broadcast();

  static StreamController<(LoggerLevel, String, DateTime)>
  get logStreamController => _logStreamController;

  static final List<(LoggerLevel, String, DateTime)> _logs = [];

  static List<(LoggerLevel, String, DateTime)> get logs => _logs;

  static void add(LoggerLevel level, String content) {
    _logStreamController.add((level, content, DateTime.now()));
    // Bounded: with logs on, every extension request lands here.
    if (_logs.length >= 1000) _logs.removeAt(0);
    _logs.add((level, content, DateTime.now()));
    // Reaches logs.txt only when logs are on.
    AppLogger.log(content, logLevel: LogLevel.values.byName(level.name));
  }

  static void clear() {
    _logs.clear();
  }
}

enum LoggerLevel { error, warning, info }
