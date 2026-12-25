import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_ai/shared/search_debouncer.dart';

void main() {
  test('SearchDebouncer coalesces rapid calls into the latest callback', () async {
    final debouncer = SearchDebouncer(delay: const Duration(milliseconds: 40));
    var calls = 0;
    var latest = '';

    debouncer.run(() {
      calls++;
      latest = 'first';
    });
    debouncer.run(() {
      calls++;
      latest = 'second';
    });
    debouncer.run(() {
      calls++;
      latest = 'third';
    });

    expect(calls, 0);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(calls, 1);
    expect(latest, 'third');
    debouncer.dispose();
  });

  test('SearchDebouncer dispose cancels pending callback', () async {
    final debouncer = SearchDebouncer(delay: const Duration(milliseconds: 40));
    var called = false;

    debouncer.run(() => called = true);
    debouncer.dispose();

    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(called, isFalse);
  });
}
