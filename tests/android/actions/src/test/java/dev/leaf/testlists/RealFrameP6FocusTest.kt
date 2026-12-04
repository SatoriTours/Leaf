package dev.leaf.testlists

import android.graphics.Rect
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import androidx.recyclerview.widget.RecyclerView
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

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="w360dp-h640dp-mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameP6FocusTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf:LeafView get()=controller.get().leaf()
    private lateinit var dir:File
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
    private fun selected()=leaf.all().filterIsInstance<TextView>()
        .any{"当前选择：record-10000" in it.text}
    private fun frame(name:String,index:Int)=File(dir,"$name-$index.lav").readBytes()
    private fun apply(vararg names:String){
        for(name in names)repeat(File(dir,"$name.count").readText().toInt()){i->
            leaf.stageNative(frame(name,i));leaf.applyNative()
        }
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(360,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(640,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,360,640)
        looper.idle()
    }
    private fun start(){
        dir=File(checkNotNull(System.getenv("LEAF_P6_FOCUS_FRAMES")),"16-virtual-list")
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(frame("directory",0))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
        apply("head-rows","jump-end","tail-rows")
    }
    private fun touch(v:View){
        val r=Rect()
        assertTrue(v.getLocalVisibleRect(r))
        leaf.offsetDescendantRectToMyCoords(v,r)
        val now=SystemClock.uptimeMillis()
        for(kind in listOf(MotionEvent.ACTION_DOWN,MotionEvent.ACTION_UP)){
            val e=MotionEvent.obtain(now,SystemClock.uptimeMillis(),kind,r.exactCenterX(),r.exactCenterY(),0)
            try {assertTrue(leaf.dispatchTouchEvent(e))}finally{e.recycle()}
            looper.idleFor(Duration.ofMillis(160))
        }
    }
    private fun trace(at:String,prior:View,rv:RecyclerView){
        val current=widget("record-10000")
        println("$at focus=${leaf.findFocus()?.tag} sameRow=${prior===current} attached=${prior.isAttachedToWindow} " +
            "offset=${rv.computeVerticalScrollOffset()}/${rv.computeVerticalScrollRange()}")
    }

    @Test fun tailFocusStaysAcrossHoldRefusalAndAcceptanceWithoutScrolling(){
        start()
        val rv=widget("p6-virtual") as RecyclerView
        var last=widget("record-10000")
        val offset=rv.computeVerticalScrollOffset()
        assertEquals(999353,offset)
        assertTrue(last.requestFocusFromTouch())
        assertSame(last,leaf.findFocus())
        apply("hold")
        trace("hold",last,rv)
        assertSame(last,widget("record-10000"))
        assertSame(last,leaf.findFocus())
        val before=ActionSink.clicks.size
        touch(last)
        assertSame(last,leaf.findFocus())
        assertEquals(before+1,ActionSink.clicks.size)
        apply("refused")
        trace("refused",last,rv)
        assertSame(last,widget("record-10000"))
        assertSame(last,leaf.findFocus())
        assertFalse(selected())
        assertEquals(offset,rv.computeVerticalScrollOffset())
        apply("release")
        last=widget("record-10000")
        assertSame(last,leaf.findFocus())
        touch(last)
        assertSame(last,leaf.findFocus())
        apply("selected")
        trace("selected",last,rv)
        assertSame(last,widget("record-10000"))
        assertSame(last,leaf.findFocus())
        assertTrue(selected())
        assertEquals(offset,rv.computeVerticalScrollOffset())
        apply("jump-start")
        assertFalse(last.isShown)
        assertNotSame(last,leaf.findFocus())
        apply("home-rows")
        assertNull(node("record-10000"))
        assertNotSame(last,leaf.findFocus())
        assertEquals(0,rv.computeVerticalScrollOffset())
        apply("scroll","scroll-rows","left")
        assertFalse(rv.isAttachedToWindow)
    }

    @Test fun movingFocusElsewhereIsNeverOverriddenByRowRefresh(){
        start()
        val last=widget("record-10000")
        val back=widget("directory-back")
        assertTrue(last.requestFocusFromTouch())
        assertTrue(back.requestFocus())
        apply("hold","refused","release","selected")
        assertSame(back,leaf.findFocus())
    }
}
