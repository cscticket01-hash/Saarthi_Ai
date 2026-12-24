import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_ai/shared/template_loading_skeleton.dart';

void main(){
  testWidgets('shared template skeleton fits compact and Windows gallery layouts',(tester)async{
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Row(children:[
      SizedBox(width:190,child:TemplateSkeletonCard(compact:true)),
      SizedBox(width:310,height:360,child:TemplateSkeletonCard()),
    ]))));
    await tester.pump(const Duration(milliseconds:200));
    expect(find.byKey(const ValueKey('template-loading-card')),findsNWidgets(2));
    expect(find.byType(ShaderMask),findsNWidgets(2));
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('reduced motion skeleton does not schedule repeating animation',(tester)async{
    await tester.pumpWidget(MaterialApp(home:MediaQuery(data:const MediaQueryData(disableAnimations:true),
      child:const Scaffold(body:TemplateSkeleton(child:TemplateFeatureSkeleton())))));
    await tester.pumpAndSettle();
    expect(find.byType(TemplateFeatureSkeleton),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
