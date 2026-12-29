import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/mobile/startup_gate.dart';
import '../lib/shared/app_resilience.dart';

void main() {
  testWidgets('Android startup gate & resilience widgets render cleanly at 375px width with zero overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final pending = Completer<void>();
    await tester.pumpWidget(
      MobileStartupGate(
        restore: () => pending.future,
        readyBuilder: (_) => MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF0B141A),
            body: Column(
              children: [
                const SkeletonHandoff(
                  loading: true,
                  itemCount: 3,
                  child: SizedBox.shrink(),
                ),
                Expanded(
                  child: EmptyStateCard(
                    icon: Icons.receipt_long_rounded,
                    title: 'No Fee Receipts Found',
                    subtitle: 'Collect a payment or adjust filters to see student receipts.',
                    actionLabel: 'Clear Filter',
                    onAction: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('No Fee Receipts Found'), findsOneWidget);
    expect(find.text('Clear Filter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
