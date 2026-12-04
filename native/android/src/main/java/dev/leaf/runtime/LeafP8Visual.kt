package dev.leaf.runtime

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewTreeObserver
import android.widget.Button
import android.widget.FrameLayout

internal data class LeafCarouselSpec(val ids:List<String>,val current:String,val playing:Boolean,
    val loop:Boolean,val disabled:Boolean,val interval:Int) {
    val canTick:Boolean get()=playing && !disabled && ids.size>1 && (loop || current!=ids.last())
    companion object {
        fun read(int:()->Int,str:()->String):LeafCarouselSpec {
            fun flag()=int().also{require(it in 0..1)}==1
            val ids=List(int().also{require(it in 0..32)}){
                str().also {require(it.isNotBlank() && it.toByteArray(Charsets.UTF_8).size<=128 && '\u0000' !in it)}
            }
            require(ids.toSet().size==ids.size)
            val active=str()
            require(if(ids.isEmpty())active.isEmpty() else active in ids)
            return LeafCarouselSpec(ids,active,flag(),flag(),flag(),int().also{require(it in 500..60_000)})
        }
    }
}
internal data class LeafCarouselCommand(val code:Int,val target:String) {
    companion object {
        const val PREVIOUS=0
        const val NEXT=1
        const val FIRST=2
        const val LAST=3
        const val CHOOSE=4
        const val PAUSE=6
        const val TICK=7
        const val TAP=8
    }
}

internal class LeafCarouselButton(context:Context):Button(context)

/** One outstanding foreground deadline, scoped to this mounted, accepted slide. */
internal class LeafCarousel(context:Context,private val request:(LeafCarousel,View?,Int)->Boolean):FrameLayout(context) {
    private var spec:LeafCarouselSpec?=null
    private var foreground=false
    private var hovering=false
    private var touching=false
    private var scheduled=false
    private val focusListener=ViewTreeObserver.OnGlobalFocusChangeListener{_,_->syncAlarm()}
    private val alarm=Runnable {
        scheduled=false
        if(eligible()){
            request(this,null,LeafCarouselCommand.TICK)
            syncAlarm()
        }
    }

    private fun eligible()=foreground && isAttachedToWindow && isShown && hasWindowFocus() &&
        !hasFocus() && !hovering && !touching && spec?.canTick==true

    private fun retireAlarm(){
        if(!scheduled)return
        removeCallbacks(alarm)
        scheduled=false
    }
    private fun syncAlarm(){
        if(!eligible()){retireAlarm();return}
        if(!scheduled)scheduled=postDelayed(alarm,checkNotNull(spec).interval.toLong())
    }
    fun install(name:String,model:LeafCarouselSpec,active:Boolean){
        if(spec!=model)retireAlarm()
        spec=model
        contentDescription=name
        foreground(active)
    }
    fun foreground(active:Boolean){
        foreground=active
        if(!active){hovering=false;touching=false}
        syncAlarm()
    }

    override fun onAttachedToWindow(){
        super.onAttachedToWindow()
        viewTreeObserver.addOnGlobalFocusChangeListener(focusListener)
        syncAlarm()
    }
    override fun onDetachedFromWindow(){
        if(viewTreeObserver.isAlive)viewTreeObserver.removeOnGlobalFocusChangeListener(focusListener)
        foreground(false)
        super.onDetachedFromWindow()
    }
    override fun onWindowFocusChanged(focused:Boolean){
        super.onWindowFocusChanged(focused)
        if(!focused)touching=false
        syncAlarm()
    }
    override fun onVisibilityChanged(changedView:View,visibility:Int){
        super.onVisibilityChanged(changedView,visibility)
        if(spec!=null)syncAlarm()
    }
    override fun dispatchTouchEvent(event:MotionEvent):Boolean {
        if(event.actionMasked==MotionEvent.ACTION_DOWN){
            touching=true
            syncAlarm()
        }
        val held=touching
        val result=super.dispatchTouchEvent(event)
        if(event.actionMasked==MotionEvent.ACTION_UP || event.actionMasked==MotionEvent.ACTION_CANCEL){
            touching=false
            syncAlarm()
        }
        // Keep the native stream through UP/CANCEL even over a passive slide.
        return result || held
    }
    override fun dispatchHoverEvent(event:MotionEvent):Boolean {
        if(event.isFromSource(InputDevice.SOURCE_MOUSE)){
            hovering=event.actionMasked!=MotionEvent.ACTION_HOVER_EXIT
            syncAlarm()
        }
        return super.dispatchHoverEvent(event)
    }

    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        val button=findFocus() as? LeafCarouselButton
        val code=when(event.keyCode){
            KeyEvent.KEYCODE_DPAD_LEFT->LeafCarouselCommand.PREVIOUS
            KeyEvent.KEYCODE_DPAD_RIGHT->LeafCarouselCommand.NEXT
            KeyEvent.KEYCODE_MOVE_HOME->LeafCarouselCommand.FIRST
            KeyEvent.KEYCODE_MOVE_END->LeafCarouselCommand.LAST
            else->-1
        }
        if(button?.isEnabled==true && code>=0){
            if(event.action==KeyEvent.ACTION_DOWN && event.repeatCount==0)request(this,button,code)
            return true
        }
        return super.dispatchKeyEvent(event)
    }
}

internal class LeafChartFrame(val width:Float,val height:Float,val background:Int,val commands:List<Mark>){
    data class Ink(val fill:Int?,val stroke:Int?,val width:Float)
    sealed interface Mark {val ink:Ink}
    data class Rect(val x:Float,val y:Float,val w:Float,val h:Float,val radius:Float,override val ink:Ink):Mark
    data class Circle(val x:Float,val y:Float,val radius:Float,override val ink:Ink):Mark
    data class Line(val x:Float,val y:Float,val x2:Float,val y2:Float,override val ink:Ink):Mark
    data class PathMark(val path:Path,override val ink:Ink):Mark
    data class Text(val x:Float,val y:Float,val size:Float,val text:String,override val ink:Ink):Mark
    companion object {
        fun read(int:()->Int,num:()->Double,str:()->String):LeafChartFrame {
            fun bounded()=num().also{require(it in -4096.0..4096.0)}.toFloat()
            fun positive()=bounded().also{require(it>0f)}
            fun brush()=if(int().also{require(it in 0..1)}==0)null else int()
            val width=positive()
            val height=positive()
            val paper=int()
            var segments=0
            val marks=List(int().also{require(it in 1..4096)}){
                val kind=int()
                val ink=Ink(brush(),brush(),bounded().also{require(it>=0f)})
                require(ink.fill!=null || ink.stroke!=null)
                when(kind){
                    0->Rect(bounded(),bounded(),positive(),positive(),bounded().also{require(it>=0f)},ink)
                    1->Circle(bounded(),bounded(),positive(),ink)
                    2->Line(bounded(),bounded(),bounded(),bounded(),ink.also{require(it.stroke!=null)})
                    3->{
                        val path=Path()
                        val n=int().also{require(it in 2..1024);segments+=it;require(segments<=40000)}
                        repeat(n){index->
                            when(int()){
                                0->{require(index==0);path.moveTo(bounded(),bounded())}
                                1->{require(index>0);path.lineTo(bounded(),bounded())}
                                3->{require(index==n-1);path.close()}
                                else->error("invalid chart path operation")
                            }
                        }
                        PathMark(path,ink)
                    }
                    4->Text(bounded(),bounded(),positive(),str().also{
                        require(it.isNotEmpty() && it.toByteArray(Charsets.UTF_8).size<=256)
                    },ink.also{require(it.fill!=null)})
                    else->error("unsupported native chart primitive")
                }
            }
            return LeafChartFrame(width,height,paper,marks)
        }
    }
}

/** The accepted CanvasFrame is projected to Android draw calls, never images or HTML. */
internal class LeafChart(context:Context):View(context) {
    private var frame:LeafChartFrame?=null
    private val paint=Paint(Paint.ANTI_ALIAS_FLAG).apply{
        strokeCap=Paint.Cap.ROUND
        strokeJoin=Paint.Join.ROUND
    }
    fun install(title:String,chart:LeafChartFrame){
        contentDescription=title
        importantForAccessibility=IMPORTANT_FOR_ACCESSIBILITY_YES
        frame=chart
        invalidate()
    }

    override fun onDraw(canvas:Canvas){
        super.onDraw(canvas)
        val chart=frame ?: return
        val scale=minOf(width/chart.width,height/chart.height)
        if(scale<=0)return
        canvas.drawColor(chart.background)
        val saved=canvas.save()
        try{
            canvas.translate((width-chart.width*scale)/2,(height-chart.height*scale)/2)
            canvas.scale(scale,scale)
            canvas.clipRect(0f,0f,chart.width,chart.height)
            val dpi=resources.displayMetrics.density
            for(mark in chart.commands){
                fun draw(color:Int,style:Paint.Style){
                    paint.color=color
                    paint.style=style
                    paint.strokeWidth=maxOf(mark.ink.width,dpi/scale)
                    when(mark){
                        is LeafChartFrame.Rect->if(mark.radius==0f)
                            canvas.drawRect(mark.x,mark.y,mark.x+mark.w,mark.y+mark.h,paint)
                        else canvas.drawRoundRect(mark.x,mark.y,mark.x+mark.w,mark.y+mark.h,mark.radius,mark.radius,paint)
                        is LeafChartFrame.Circle->canvas.drawCircle(mark.x,mark.y,mark.radius,paint)
                        is LeafChartFrame.Line->canvas.drawLine(mark.x,mark.y,mark.x2,mark.y2,paint)
                        is LeafChartFrame.PathMark->canvas.drawPath(mark.path,paint)
                        is LeafChartFrame.Text->{
                            paint.textSize=maxOf(mark.size,10*dpi/scale)
                            canvas.drawText(mark.text,mark.x,mark.y-paint.ascent(),paint)
                        }
                    }
                }
                mark.ink.fill?.let{draw(it,Paint.Style.FILL)}
                mark.ink.stroke?.let{draw(it,Paint.Style.STROKE)}
            }
        } finally{canvas.restoreToCount(saved)}
    }
}
