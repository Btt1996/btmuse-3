import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/theme/bt_flow_tokens.dart';
import 'package:btmu/app/widgets/bt_controls_family.dart';

void main() {
  test('quarter ramp hits Ahmed stops', () {
    expect(btQuarterRamp(0), BtFlowColors.ivory);
    expect(btQuarterRamp(0.25), BtFlowColors.blueCurrentBright);
    expect(btQuarterRamp(0.5), BtFlowColors.blueBase);
    expect(btQuarterRamp(0.75), BtFlowColors.crimsonBright);
    expect(btQuarterRamp(1), BtFlowColors.crimsonBright);
  });

  testWidgets('family widgets build', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const BtOilBubble(size: 40),
              BtRadio(selected: true, onTap: () {}),
              BtChecklistTile(label: 'x', checked: true, onTap: () {}),
              const BtSeekBar(value: 0.5),
              const BtVolumeBar(value: 0.8),
              const BtProgressBar(value: 0.3),
              BtDirectionalChip(
                  label: 'chip', selected: true, onTap: () {}, index: 2),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(BtOilBubble), findsOneWidget);
    expect(find.text('chip'), findsOneWidget);
  });
}
