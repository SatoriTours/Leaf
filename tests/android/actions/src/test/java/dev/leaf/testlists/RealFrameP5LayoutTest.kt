package dev.leaf.testlists

import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.view.accessibility.AccessibilityNodeInfo
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.CompoundButton
import android.widget.ScrollView
import android.widget.TextView
import dev.leaf.runtime.LeafView
import java.io.File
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
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameP5LayoutTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf:LeafView get()=controller.get().leaf()
    private lateinit var dir:File
    private val frames get()=File(checkNotNull(System.getenv("LEAF_P5_LAYOUT_FRAMES")))
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this) + if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun node(key:String):View?=leaf.all().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun widget(key:String)=checkNotNull(node(key))
    private fun text(value:String)=leaf.all().filterIsInstance<TextView>().any{it.text.toString()==value}
    private fun frame(name:String)=File(dir,"$name.lav").readBytes()
    private fun layout(w:Int=360,h:Int=640){
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(w,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(h,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,w,h)
    }
    private fun apply(vararg names:String){
        for(name in names){leaf.stageNative(frame(name));leaf.applyNative()}
        layout()
    }
    private fun geometry(name:String,w:Int,h:Int){
        leaf.stageNative(frame(name))
        leaf.applyNative()
        layout(w,h)
    }
    private fun host(initial:ByteArray){
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(initial)
        leaf.editorsActiveNative(true)
        ActionSink.reset()
    }
    private fun start(abi:Int,demo:String){
        dir=File(frames,"$abi-$demo")
        host(frame("directory"))
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private fun key(code:Int,t:Long=1){
        assertTrue(leaf.dispatchKeyEvent(KeyEvent(t,t,KeyEvent.ACTION_DOWN,code,0)))
        leaf.dispatchKeyEvent(KeyEvent(t,t+1,KeyEvent.ACTION_UP,code,0))
    }
    private fun touch(v:View,action:Int,x:Float,y:Float,t:Long=0L):Boolean {
        val e=MotionEvent.obtain(0,t,action,x,y,0)
        return try{v.dispatchTouchEvent(e)}finally{e.recycle()}
    }
    private fun tap(v:View) {
        val r=Rect(0,0,v.width,v.height)
        leaf.offsetDescendantRectToMyCoords(v,r)
        assertTrue(touch(leaf,MotionEvent.ACTION_DOWN,r.exactCenterX(),r.exactCenterY()))
        touch(leaf,MotionEvent.ACTION_UP,r.exactCenterX(),r.exactCenterY(),25L)
        shadowOf(android.os.Looper.getMainLooper()).idle()
    }

    @Test fun nativeViewportMovesByTouchAndKeyboardAndLeaves(){
        start(15,"scrollable")
        val view=widget("p5-scroll") as ScrollView
        assertEquals("滚动浏览更新记录",view.contentDescription)
        assertTrue(view.canScrollVertically(1))
        val x=view.width/2f
        val y=view.height-12f
        assertTrue(touch(view,MotionEvent.ACTION_DOWN,x,y))
        touch(view,MotionEvent.ACTION_MOVE,x,y-48,20)
        touch(view,MotionEvent.ACTION_MOVE,x,12f,50)
        touch(view,MotionEvent.ACTION_UP,x,12f,65)
        assertTrue(view.scrollY>0)
        assertTrue(view.requestFocus())
        key(KeyEvent.KEYCODE_MOVE_END)
        assertFalse(view.canScrollVertically(1))
        assertTrue(text("8 · 完成浏览器预览"))
        geometry("compact",300,250)
        assertSame(view,widget("p5-scroll"))
        geometry("restored",360,640)
        apply("left")
        assertNull(node("p5-scroll"))
        assertFalse(view.isAttachedToWindow)
    }

    @Test fun resizeTouchKeyAndCancelUseOnlyAcceptedGeometry(){
        start(16,"resizable")
        val grip=widget("split-grip")
        val left=widget("split-left")
        val right=widget("split-right")
        val oldWidth=left.width
        val range=grip.createAccessibilityNodeInfo().rangeInfo
        assertEquals(42f,range.current,0f)
        assertEquals(25f,range.min,0f)
        assertEquals(75f,range.max,0f)
        val y=grip.height/2f
        val x=grip.width/2f
        val width=(grip.parent as View).width-grip.width
        fun position(permille:Int)=width*permille/1000f-grip.left+x
        assertTrue(touch(grip,MotionEvent.ACTION_DOWN,x,y))
        touch(grip,MotionEvent.ACTION_MOVE,position(620),y,30)
        key(KeyEvent.KEYCODE_ESCAPE)
        touch(grip,MotionEvent.ACTION_UP,position(620),y,40)
        assertTrue(ActionSink.splits.isEmpty())
        assertTrue(touch(grip,MotionEvent.ACTION_DOWN,x,y))
        touch(grip,MotionEvent.ACTION_MOVE,position(620),y,25)
        touch(grip,MotionEvent.ACTION_CANCEL,position(620),y,45)
        assertTrue(ActionSink.splits.isEmpty())
        assertTrue(touch(grip,MotionEvent.ACTION_DOWN,x,y))
        touch(grip,MotionEvent.ACTION_MOVE,position(620),y,25)
        assertEquals(oldWidth,left.width)
        touch(grip,MotionEvent.ACTION_UP,position(620),y,45)
        assertEquals(listOf(620),ActionSink.splits)
        assertEquals(oldWidth,left.width)
        apply("resized","hold")
        val accepted=left.width
        assertTrue(accepted>oldWidth)
        assertTrue(grip.requestFocus())
        key(KeyEvent.KEYCODE_MOVE_HOME,3)
        assertEquals(250,ActionSink.splits.last())
        apply("refused")
        assertEquals(accepted,left.width)
        assertEquals(62f,grip.createAccessibilityNodeInfo().rangeInfo.current,0f)
        apply("release")
        geometry("compact",200,460)
        assertTrue(left.width<100 && right.width<120)
        assertEquals(100f/120f,left.width.toFloat()/right.width,0.02f)
        geometry("restored",360,640)
        assertEquals(accepted,left.width)
        assertTrue(right.width>=120)
        assertTrue(touch(grip,MotionEvent.ACTION_DOWN,x,y))
        touch(grip,MotionEvent.ACTION_MOVE,900f,y,25)
        touch(grip,MotionEvent.ACTION_UP,900f,y,40)
        assertEquals(750,ActionSink.splits.last())
        apply("max","left")
        assertFalse(grip.isAttachedToWindow)
    }

    @Test fun actualStatusAndThemeAreVisible(){
        start(15,"status-bar")
        val status=widget("p5-status")
        assertTrue(text("已连接"))
        val light=(leaf.background as ColorDrawable).color
        val lightStatus= (status as ViewGroup).getChildAt(0) as TextView
        val oldStatusInk=lightStatus.currentTextColor
        tap(widget("status-change"))
        apply("offline")
        assertTrue(text("已离线"))
        assertTrue(status.contentDescription.toString().contains("已离线"))
        tap(widget("window-theme"))
        apply("theme")
        assertNotEquals(light,(leaf.background as ColorDrawable).color)
        assertNotEquals(oldStatusInk,lightStatus.currentTextColor)
        tap(widget("status-change"))
        apply("online")
        assertTrue(text("已连接"))
    }

    @Test fun formalToolbarUsesNativeToolsInSharedOrder(){
        start(16,"toolbar")
        val toolbar=widget("p5-toolbar") as ScrollView
        val select=widget("select")
        val restore=widget("restore")
        val pan=widget("pan") as CompoundButton
        assertEquals(select.top,restore.top)
        geometry("narrow",230,480)
        assertEquals(select.top,pan.top)
        assertTrue(restore.top>pan.top)
        assertSame(toolbar,widget("p5-toolbar"))
        tap(pan)
        apply("pan")
        assertTrue(pan.isChecked)
        tap(widget("grid"))
        apply("grid")
        tap(restore)
        apply("reset")
        geometry("wide",360,640)
        assertEquals(select.top,restore.top)
        assertFalse(pan.isChecked)
    }

    @Test fun separatePressureToolsCanReachTailAndRestoreOneRow(){
        dir=frames
        host(frame("pressure-narrow"))
        apply("pressure-narrow");layout(230,640)
        val viewport=widget("pressure-tools") as ScrollView
        val first=widget("tool-1") as Button
        val disabled=widget("tool-14") as Button
        val prior=widget("tool-13") as Button
        val following=widget("tool-15") as Button
        val last=widget("tool-16") as Button
        assertTrue(viewport.canScrollVertically(1))
        assertTrue(last.top>viewport.height)
        assertFalse(disabled.isEnabled)
        disabled.performClick()
        assertTrue(ActionSink.clicks.isEmpty())
        assertTrue(prior.requestFocus())
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        assertSame(following,leaf.findFocus())
        key(KeyEvent.KEYCODE_MOVE_END,2)
        assertSame(last,leaf.findFocus())
        assertTrue(viewport.scrollY>0)
        val visible=Rect()
        assertTrue(last.getGlobalVisibleRect(visible))
        assertEquals(last.height,visible.height())
        key(KeyEvent.KEYCODE_ENTER,3)
        assertEquals(1,ActionSink.clicks.size)
        tap(last)
        assertEquals(2,ActionSink.clicks.size)
        assertEquals(ActionSink.clicks[0].handle,ActionSink.clicks[1].handle)
        geometry("pressure-wide",1280,640)
        assertSame(last,widget("tool-16"))
        assertEquals(first.top,last.top)
        assertEquals(0,viewport.scrollY)
        assertFalse(viewport.canScrollVertically(1))
    }
}
