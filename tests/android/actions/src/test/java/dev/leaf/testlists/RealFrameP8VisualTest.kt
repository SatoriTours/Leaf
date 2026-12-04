package dev.leaf.testlists

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.os.Looper
import android.os.SystemClock
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.ListView
import android.widget.TextView
import dev.leaf.runtime.LeafView
import java.io.File
import java.time.Duration
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk=[34],qualifiers="w360dp-h700dp-mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameP8VisualTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private lateinit var dir:File
    private val leaf:LeafView get()=controller.get().leaf()
    private val looper get()=shadowOf(Looper.getMainLooper())
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun node(key:String)=leaf.all().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun widget(key:String)=checkNotNull(node(key))
    private fun frame(name:String,i:Int)=File(dir,"$name-$i.lav").readBytes()
    private fun apply(name:String,width:Int=360){
        repeat(File(dir,"$name.count").readText().toInt()){i->
            leaf.stageNative(frame(name,i));leaf.applyNative()
        }
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(width,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(700,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,width,700)
        looper.idle()
    }
    private fun start(abi:Int,demo:String){
        dir=File(checkNotNull(System.getenv("LEAF_P8_VISUAL_FRAMES")),"$abi-$demo")
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        controller.windowFocusChanged(true)
        leaf.bindNative(frame("directory",0))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private fun click(key:String){
        val n=ActionSink.checks.size
        val clicked=widget(key).performClick()
        looper.idle()
        assertTrue("no action $key",clicked || ActionSink.checks.size>n)
    }
    private fun delay(ms:Long)=looper.idleFor(Duration.ofMillis(ms))
    private data class Shape(val kind:String,val box:RectF,val color:Int,val style:Paint.Style)
    private class TracedCanvas(bitmap:Bitmap):Canvas(bitmap){
        val shapes=mutableListOf<Shape>()
        val captions=mutableListOf<String>()
        override fun drawRect(left:Float,top:Float,right:Float,bottom:Float,p:Paint){
            shapes+=Shape("rect",RectF(left,top,right,bottom),p.color,p.style)
            super.drawRect(left,top,right,bottom,p)
        }
        override fun drawPath(path:Path,p:Paint){
            val box=RectF()
            path.computeBounds(box,true)
            shapes+=Shape("path",box,p.color,p.style)
            super.drawPath(path,p)
        }
        override fun drawLine(x1:Float,y1:Float,x2:Float,y2:Float,p:Paint){
            shapes+=Shape("line",RectF(x1,y1,x2,y2),p.color,p.style)
            super.drawLine(x1,y1,x2,y2,p)
        }
        override fun drawCircle(cx:Float,cy:Float,r:Float,p:Paint){
            shapes+=Shape("circle",RectF(cx-r,cy-r,cx+r,cy+r),p.color,p.style)
            super.drawCircle(cx,cy,r,p)
        }
        override fun drawText(text:String,x:Float,y:Float,p:Paint){
            captions+=text
            super.drawText(text,x,y,p)
        }
    }
    private fun draw():TracedCanvas {
        val view=widget("chart-canvas")
        assertTrue(view.width>0 && view.height>0)
        val shown=Rect()
        assertTrue(view.getGlobalVisibleRect(shown))
        assertEquals(view.height,shown.height())
        val bitmap=Bitmap.createBitmap(view.width,view.height,Bitmap.Config.ARGB_8888)
        val canvas=TracedCanvas(bitmap)
        view.draw(canvas)
        val colors=IntArray(bitmap.width*bitmap.height)
        bitmap.getPixels(colors,0,bitmap.width,0,0,bitmap.width,bitmap.height)
        assertTrue("no native chart pixels",colors.toSet().size>5)
        return canvas
    }

    @Test fun chartDrawsFiveSharedFramesAndNativeDetails(){
        start(16,"chart")
        val page=widget("chart-canvas")
        val blue=Color.parseColor("#245de7")
        val orange=Color.parseColor("#ab4a0b")
        val line=draw()
        val bluePaths=line.shapes.filter{it.kind=="path" && it.color==blue}
        assertEquals(2,bluePaths.size)
        assertTrue(bluePaths[0].box.right<bluePaths[1].box.left)
        assertTrue(line.captions.containsAll(listOf("1","7")))
        click("chart-data-toggle")
        apply("details")
        val table=widget("items") as ListView
        fun row(i:Int)= (table.adapter.getView(i,null,table) as TextView).text.toString()
        assertEquals(14,table.count)
        assertTrue(row(2).contains("缺值"))
        click("chart-kind-bar")
        apply("bar")
        val bar=draw().shapes
        val baseline=bar.single{it.kind=="line" && it.color==Color.parseColor("#202631")}.box.top
        val columns=bar.filter{it.kind=="rect" && it.color in listOf(blue,orange)}
        assertTrue(columns.any{it.box.top<baseline && it.box.bottom==baseline})
        assertTrue(columns.any{it.box.top==baseline && it.box.bottom>baseline})
        val positive=columns.first{it.color==blue}.box
        val negative=columns.first{it.color==orange}.box
        assertTrue(positive.right<negative.left && negative.left-positive.left<466f/7)
        assertTrue(positive.top<baseline && negative.bottom>baseline)
        assertTrue(row(7).contains("-5.0"))
        click("chart-kind-area")
        apply("area")
        assertTrue(draw().shapes.any{it.kind=="path" && it.style==Paint.Style.FILL && Color.alpha(it.color)<255})
        click("chart-kind-pie")
        apply("pie")
        val pie=draw()
        assertEquals(7,pie.shapes.count{it.kind=="path" && it.style==Paint.Style.FILL})
        assertTrue(pie.captions.contains("1"))
        assertEquals(7,table.count)
        assertTrue(row(0).contains("%"))
        click("chart-kind-candle")
        apply("candle")
        val candles=draw().shapes
        assertEquals(7,candles.count{it.kind=="line" && it.color==blue && it.box.left==it.box.right})
        assertEquals(7,candles.count{it.kind=="rect" && it.style==Paint.Style.STROKE})
        assertEquals(7,table.count)
        assertTrue(row(0).contains("开") && row(0).contains("收"))
        click("window-theme")
        apply("dark")
        val dark=draw().shapes
        assertTrue(dark.any{it.color==Color.parseColor("#8db8ff")})
        assertFalse(dark.any{it.color==blue})
        val width=page.width
        apply("narrow",236)
        assertSame(page,widget("chart-canvas"))
        assertTrue(page.width<width)
        assertTrue(draw().captions.contains("7"))
        apply("wide")
        click("chart-data-toggle")
        apply("hide")
        assertFalse(table.isAttachedToWindow)
    }

    private fun action(code:Int){
        val fact=ActionSink.carouselFacts.last()
        assertEquals(code,fact.action)
        assertEquals(fact.revision,fact.binding)
        assertEquals(code==7,fact.source==0L)
    }
    private fun key(code:Int){
        val now=SystemClock.uptimeMillis()
        leaf.dispatchKeyEvent(KeyEvent(now,now,KeyEvent.ACTION_DOWN,code,0))
        leaf.dispatchKeyEvent(KeyEvent(now,now+1,KeyEvent.ACTION_UP,code,0))
        looper.idle()
    }
    private fun pointer(root:View,kind:Int,mouse:Boolean=false){
        val now=SystemClock.uptimeMillis()
        val event=MotionEvent.obtain(now,now,kind,10f,10f,0)
        event.source=if(mouse)InputDevice.SOURCE_MOUSE else InputDevice.SOURCE_TOUCHSCREEN
        try{
            if(mouse)root.dispatchGenericMotionEvent(event)
            else root.dispatchTouchEvent(event)
        } finally{event.recycle()}
    }

    @Test fun carouselRetiresOldSlideDeadlineAndWaitsForForegroundWindow(){
        start(16,"carousel")
        click("carousel-play")
        apply("playing")
        delay(2200)
        assertEquals(1,ActionSink.carouselFacts.size)
        click("carousel-next")
        apply("image")
        val accepted=ActionSink.carouselFacts.size
        delay(1300)
        assertEquals(accepted,ActionSink.carouselFacts.size)
        controller.windowFocusChanged(false)
        delay(4300)
        assertEquals(accepted,ActionSink.carouselFacts.size)
        controller.windowFocusChanged(true)
        delay(3499)
        assertEquals(accepted,ActionSink.carouselFacts.size)
        delay(1)
        assertEquals(accepted+1,ActionSink.carouselFacts.size)
        action(7)
    }

    @Test fun carouselPausesForRealFocusTouchMouseAndRetiresWhileInactive(){
        start(15,"carousel")
        val root=widget("p8-carousel")
        val play=widget("carousel-play")
        val next=widget("carousel-next")
        val outside=widget("directory-back")
        click("carousel-play")
        action(8)
        apply("playing")
        assertTrue(next.requestFocusFromTouch())
        val baseline=ActionSink.carouselFacts.size
        delay(4100)
        assertEquals(baseline,ActionSink.carouselFacts.size)
        assertTrue(outside.requestFocus())
        pointer(root,MotionEvent.ACTION_DOWN)
        delay(4100)
        assertEquals(baseline,ActionSink.carouselFacts.size)
        pointer(root,MotionEvent.ACTION_UP)
        pointer(root,MotionEvent.ACTION_HOVER_ENTER,true)
        delay(4100)
        assertEquals(baseline,ActionSink.carouselFacts.size)
        pointer(root,MotionEvent.ACTION_HOVER_EXIT,true)
        delay(3499)
        assertEquals(baseline,ActionSink.carouselFacts.size)
        delay(1)
        assertEquals(baseline+1,ActionSink.carouselFacts.size)
        action(7)
        apply("image")
        assertNotNull(node("carousel-photo"))
        click("carousel-reject")
        apply("hold")
        assertTrue(next.requestFocusFromTouch())
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        action(1)
        assertNull(node("carousel-draft"))
        apply("refused")
        assertNotNull(node("carousel-photo"))
        click("carousel-reject")
        apply("release")
        click("carousel-next")
        apply("draft")
        val draft=widget("carousel-draft") as EditText
        assertTrue(draft.requestFocus())
        draft.setText("原生轮播草稿😀")
        assertEquals("原生轮播草稿😀",ActionSink.inputs.last().value)
        apply("typed")
        val duringEdit=ActionSink.carouselFacts.size
        draft.setSelection(draft.length())
        key(KeyEvent.KEYCODE_MOVE_HOME)
        assertEquals(duringEdit,ActionSink.carouselFacts.size)
        assertEquals(0,draft.selectionStart)
        assertSame(draft,leaf.findFocus())
        delay(4000)
        assertEquals(duringEdit,ActionSink.carouselFacts.size)
        assertTrue(next.requestFocusFromTouch())
        key(KeyEvent.KEYCODE_MOVE_END)
        action(3)
        apply("end")
        assertFalse(draft.isAttachedToWindow)
        assertTrue(outside.requestFocus())
        val ended=ActionSink.carouselFacts.size
        delay(4000)
        assertEquals(ended,ActionSink.carouselFacts.size)
        click("carousel-loop")
        apply("loop")
        delay(3500)
        action(7)
        apply("wrapped")
        click("carousel-next")
        apply("image-again")
        click("carousel-next")
        apply("draft-again")
        assertEquals("原生轮播草稿😀",(widget("carousel-draft") as EditText).text.toString())
        click("carousel-play")
        apply("stopped")
        val stopped=ActionSink.carouselFacts.size
        delay(4000)
        assertEquals(stopped,ActionSink.carouselFacts.size)
        apply("disabled");apply("enabled")
        click("carousel-play")
        apply("before-pause")
        leaf.editorsActiveNative(false)
        val paused=ActionSink.carouselFacts.size
        delay(4100)
        assertEquals(paused,ActionSink.carouselFacts.size)
        leaf.editorsActiveNative(true)
        apply("resumed")
        delay(3499)
        assertEquals(paused,ActionSink.carouselFacts.size)
        apply("left")
        delay(5000)
        assertFalse(root.isAttachedToWindow)
        assertEquals(paused,ActionSink.carouselFacts.size)
        apply("reopen")
        assertNotSame(play,widget("carousel-play"))
        assertEquals("原生轮播草稿😀",(widget("carousel-draft") as EditText).text.toString())
    }
}
