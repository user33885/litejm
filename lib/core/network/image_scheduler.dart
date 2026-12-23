import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';

enum ImageLoadPriority {
  high,
  normal,
  low,
}

class _SharedTask<T> {
  _SharedTask({
    required this.key,
    required this.priority,
    required this.work,
    required this.sharedToken,
  });

  final String key;
  ImageLoadPriority priority;
  final Future<T> Function(CancelToken sharedToken) work;
  final CancelToken sharedToken;
  final List<Completer<T>> waiters = [];
  bool started = false;
  bool completed = false;
  bool cancelledAll = false;
}

/// Priority-aware concurrency limiter, in-flight deduplicator, and ref-counted
/// cancellation scheduler for comic covers and pages.
class ImageLoadScheduler {
  ImageLoadScheduler({int maxConcurrent = 6})
      : _maxConcurrent = maxConcurrent.clamp(1, 12);

  int _maxConcurrent;
  int _active = 0;

  int get maxConcurrent => _maxConcurrent;

  void setMaxConcurrent(int next) {
    final clamped = next.clamp(1, 12);
    if (_maxConcurrent == clamped) return;
    _maxConcurrent = clamped;
    _pump();
  }

  final Queue<_SharedTask<dynamic>> _highQueue = Queue();
  final Queue<_SharedTask<dynamic>> _normalQueue = Queue();
  final Queue<_SharedTask<dynamic>> _lowQueue = Queue();
  final Map<String, _SharedTask<dynamic>> _tasks = {};

  int get activeCount => _active;
  int get queuedCount =>
      _highQueue.length + _normalQueue.length + _lowQueue.length;

  Future<T> schedule<T>({
    required String dedupeKey,
    required Future<T> Function(CancelToken sharedToken) work,
    ImageLoadPriority priority = ImageLoadPriority.normal,
    CancelToken? cancelToken,
  }) {
    if (cancelToken?.isCancelled ?? false) {
      return Future<T>.error(
        DioException.requestCancelled(
          requestOptions: RequestOptions(path: dedupeKey),
          reason: cancelToken?.cancelError?.error,
        ),
      );
    }

    final existing = _tasks[dedupeKey];
    if (existing != null && !existing.completed && !existing.cancelledAll) {
      final typed = existing as _SharedTask<T>;
      if (!typed.started && priority.index < typed.priority.index) {
        _promoteQueuedTask(typed, priority);
      }
      return _attachWaiter<T>(typed, cancelToken);
    }

    final task = _SharedTask<T>(
      key: dedupeKey,
      priority: priority,
      work: work,
      sharedToken: CancelToken(),
    );
    _tasks[dedupeKey] = task;
    final future = _attachWaiter<T>(task, cancelToken);

    _enqueue(task);
    _pump();
    return future;
  }

  Future<T> _attachWaiter<T>(_SharedTask<T> task, CancelToken? cancelToken) {
    final waiter = Completer<T>();
    task.waiters.add(waiter);

    if (cancelToken != null) {
      cancelToken.whenCancel.then((err) {
        if (waiter.isCompleted) return;
        task.waiters.remove(waiter);
        waiter.completeError(err);
        if (task.waiters.isEmpty && !task.completed) {
          task.cancelledAll = true;
          if (!task.sharedToken.isCancelled) {
            task.sharedToken.cancel(err.error);
          }
          if (!task.started) {
            _removeFromQueues(task);
            _tasks.remove(task.key);
          }
        }
      });
    }

    return waiter.future;
  }

  void _enqueue(_SharedTask<dynamic> task) {
    switch (task.priority) {
      case ImageLoadPriority.high:
        _highQueue.addLast(task);
      case ImageLoadPriority.normal:
        _normalQueue.addLast(task);
      case ImageLoadPriority.low:
        _lowQueue.addLast(task);
    }
  }

  void _removeFromQueues(_SharedTask<dynamic> task) {
    _highQueue.remove(task);
    _normalQueue.remove(task);
    _lowQueue.remove(task);
  }

  void _promoteQueuedTask(
    _SharedTask<dynamic> task,
    ImageLoadPriority nextPriority,
  ) {
    _removeFromQueues(task);
    task.priority = nextPriority;
    _enqueue(task);
  }

  void _pump() {
    while (_active < _maxConcurrent) {
      final task = _dequeueNext();
      if (task == null) break;
      if (task.cancelledAll || task.waiters.isEmpty) {
        _tasks.remove(task.key);
        continue;
      }
      task.started = true;
      _active++;
      _runTask(task);
    }
  }

  _SharedTask<dynamic>? _dequeueNext() {
    if (_highQueue.isNotEmpty) return _highQueue.removeFirst();
    if (_normalQueue.isNotEmpty) return _normalQueue.removeFirst();
    if (_lowQueue.isNotEmpty) return _lowQueue.removeFirst();
    return null;
  }

  Future<void> _runTask<T>(_SharedTask<T> task) async {
    try {
      final result = await task.work(task.sharedToken);
      task.completed = true;
      final snapshot = List<Completer<T>>.from(task.waiters);
      task.waiters.clear();
      for (final w in snapshot) {
        if (!w.isCompleted) w.complete(result);
      }
    } catch (e, st) {
      task.completed = true;
      final snapshot = List<Completer<T>>.from(task.waiters);
      task.waiters.clear();
      for (final w in snapshot) {
        if (!w.isCompleted) w.completeError(e, st);
      }
    } finally {
      if (_tasks[task.key] == task) {
        _tasks.remove(task.key);
      }
      _active--;
      _pump();
    }
  }
}
