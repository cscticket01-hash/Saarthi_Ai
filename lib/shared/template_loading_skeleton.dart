import 'package:flutter/material.dart';

/// Shared, theme-aware skeleton for template galleries. No fake percentages.
class TemplateSkeleton extends StatefulWidget {
  const TemplateSkeleton({super.key,required this.child});
  final Widget child;
  @override State<TemplateSkeleton> createState()=>_TemplateSkeletonState();
}
class _TemplateSkeletonState extends State<TemplateSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _animation=AnimationController(vsync:this,duration:const Duration(milliseconds:1600));
  @override void didChangeDependencies(){
    super.didChangeDependencies();
    if(MediaQuery.disableAnimationsOf(context)||!TickerMode.of(context)){
      _animation.stop();_animation.value=0;
    }else if(!_animation.isAnimating){_animation.repeat();}
  }
  @override void dispose(){_animation.dispose();super.dispose();}
  @override Widget build(BuildContext context){
    final colors=Theme.of(context).colorScheme;
    final base=Color.alphaBlend(colors.onSurface.withValues(alpha:.10),colors.surface);
    final shine=Color.alphaBlend(colors.onSurface.withValues(alpha:.035),colors.surface);
    final reduced=MediaQuery.disableAnimationsOf(context);
    return Semantics(label:'Loading',child:ExcludeSemantics(child:RepaintBoundary(
      child:AnimatedBuilder(animation:_animation,child:widget.child,builder:(_,child){
        final offset=reduced?0.0:_animation.value*3.0-1.5;
        return ShaderMask(blendMode:BlendMode.srcIn,
          shaderCallback:(bounds)=>LinearGradient(begin:Alignment(offset-1.0,0),end:Alignment(offset+1.0,.12),
            colors:reduced?[base,base,base]:[base,shine,base],stops:const [0,.5,1]).createShader(bounds),
          child:child);
      }),
    )));
  }
}
class SkeletonBlock extends StatelessWidget {
  const SkeletonBlock({super.key,required this.width,required this.height,this.radius=5});
  final double width,height,radius;
  @override Widget build(BuildContext context)=>Container(width:width,height:height,
    decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(radius)));
}
class TemplateSkeletonCard extends StatelessWidget {
  const TemplateSkeletonCard({super.key,this.compact=false});
  final bool compact;
  @override Widget build(BuildContext context){
    final colors=Theme.of(context).colorScheme;
    return Card(key:const ValueKey('template-loading-card'),margin:compact?EdgeInsets.zero:null,
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(compact?14:16),side:BorderSide(color:colors.outlineVariant)),
      child:Padding(padding:EdgeInsets.all(compact?12:18),child:TemplateSkeleton(
        child:Column(mainAxisSize:compact?MainAxisSize.min:MainAxisSize.max,crossAxisAlignment:CrossAxisAlignment.start,children:[
          const SkeletonBlock(width:58,height:18),
          const SizedBox(height:12),
          if(compact)const SizedBox(height:142,child:SkeletonBlock(width:double.infinity,height:142))
          else const Expanded(child:SkeletonBlock(width:double.infinity,height:double.infinity)),
          const SizedBox(height:16),
          const SkeletonBlock(width:double.infinity,height:13),
          const SizedBox(height:8),
          const FractionallySizedBox(widthFactor:.72,child:SkeletonBlock(width:double.infinity,height:12)),
          const SizedBox(height:10),
          const FractionallySizedBox(widthFactor:.56,child:SkeletonBlock(width:double.infinity,height:9)),
          const SizedBox(height:12),
          Row(children:[
            const Expanded(child:SkeletonBlock(width:double.infinity,height:30,radius:16)),
            if(!compact)...[const SizedBox(width:10),const Expanded(child:SkeletonBlock(width:double.infinity,height:30,radius:16))],
          ]),
        ]),
      )));
  }
}
class TemplateFeatureSkeleton extends StatelessWidget {
  const TemplateFeatureSkeleton({super.key});
  @override Widget build(BuildContext context)=>const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    SizedBox(height:8),
    Row(children:[Expanded(child:SkeletonBlock(width:double.infinity,height:14)),SizedBox(width:28),SkeletonBlock(width:44,height:24,radius:14)]),
    SizedBox(height:14),SkeletonBlock(width:116,height:12),
    SizedBox(height:10),SkeletonBlock(width:double.infinity,height:12),
    SizedBox(height:16),Align(alignment:Alignment.centerRight,child:SkeletonBlock(width:76,height:34,radius:18)),
  ]);
}
