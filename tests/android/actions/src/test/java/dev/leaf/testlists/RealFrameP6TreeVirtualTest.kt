package dev.leaf.testlists

import android.graphics.Rect
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.ListView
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
class RealFrameP6TreeVirtualTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf:LeafView get()=controller.get().leaf()
    private lateinit var dir:File
    private val looper get()=shadowOf(Looper.getMainLooper())
    @After fun close(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun node(key:String)=leaf.all().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun widget(key:String)=checkNotNull(node(key))
    private fun row(list:ListView,id:String)=list.all().singleOrNull{it.tag==id} as? TextView
    private fun caption(value:String)=leaf.all().filterIsInstance<TextView>().any{value in it.text.toString()}
    private fun frame(name:String,index:Int)=File(dir,"$name-$index.lav").readBytes()
    private fun layout(){
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(360,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(640,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,360,640)
        looper.idle()
    }
    private fun apply(vararg names:String){
        for(name in names)repeat(File(dir,"$name.count").readText().toInt()){ i->
            leaf.stageNative(frame(name,i));leaf.applyNative()
        }
        layout()
    }
    private fun start(abi:Int,demo:String){
        dir=File(checkNotNull(System.getenv("LEAF_P6_TREE_FRAMES")),"$abi-$demo")
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(frame("directory",0))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private fun key(code:Int){
        val now=SystemClock.uptimeMillis()
        leaf.dispatchKeyEvent(KeyEvent(now,now,KeyEvent.ACTION_DOWN,code,0))
        leaf.dispatchKeyEvent(KeyEvent(now,now+1,KeyEvent.ACTION_UP,code,0))
        looper.idle()
    }
    private fun tap(v:View,xInView:Float?=null){
        val r=Rect()
        assertTrue("not visible: ${v.tag}",v.getLocalVisibleRect(r))
        val x=r.left+(xInView ?: (r.width()/2f))
        val center=Rect(x.toInt(),r.centerY(),x.toInt()+1,r.centerY()+1)
        leaf.offsetDescendantRectToMyCoords(v,center)
        val now=SystemClock.uptimeMillis()
        fun send(action:Int){
            val e=MotionEvent.obtain(now,SystemClock.uptimeMillis(),action,center.left.toFloat(),center.top.toFloat(),0)
            try {assertTrue(leaf.dispatchTouchEvent(e))}finally{e.recycle()}
        }
        send(MotionEvent.ACTION_DOWN)
        looper.idleFor(Duration.ofMillis(150))
        send(MotionEvent.ACTION_UP)
        looper.idleFor(Duration.ofMillis(350))
    }
    private fun fact(action:Int,index:Int){
        val f=ActionSink.dataFacts.last()
        assertEquals(action,f.action)
        assertEquals(index,f.index)
        assertEquals(f.revision,f.binding)
    }

    @Test fun treeUsesAcceptedHierarchyLoadingRetryAndRealKeyboardAndTouch(){
        start(15,"tree")
        val tree=widget("items") as ListView
        assertEquals("项目文件树",tree.contentDescription)
        assertEquals(6,tree.count)
        val initial=checkNotNull(row(tree,"tokens"))
        val child=checkNotNull(row(tree,"colors"))
        assertTrue(child.paddingLeft>initial.paddingLeft)
        assertTrue(initial.createAccessibilityNodeInfo().actionList.contains(
            AccessibilityNodeInfo.AccessibilityAction.ACTION_COLLAPSE))
        tap(initial,20f)
        fact(5,1)
        assertNotNull(row(tree,"colors"))  // Request alone must not remove its descendant.
        apply("collapsed")
        assertEquals(5,tree.count)
        assertNull(row(tree,"colors"))

        assertTrue(tree.requestFocus())
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        fact(4,1)
        apply("expanded","hold")
        key(KeyEvent.KEYCODE_MOVE_END)
        fact(0,4) // Disabled private folder is after examples, never takes the cursor.
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        fact(4,4)
        apply("refused","release")
        assertEquals(6,tree.count)
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        fact(4,4)
        apply("loading")
        val loading=checkNotNull(row(tree,"examples"))
        assertTrue(loading.text.toString().contains("加载中"))
        val before=ActionSink.dataFacts.size
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        assertEquals(before,ActionSink.dataFacts.size)
        tap(widget("p6-tree-failure"))
        apply("failed")
        assertTrue(checkNotNull(row(tree,"examples")).text.toString().contains("失败"))
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        fact(4,4)
        apply("retry")
        tap(widget("p6-tree-complete"))
        apply("loaded")
        key(KeyEvent.KEYCODE_MOVE_END)
        fact(0,6)
        val main=checkNotNull(row(tree,"example-main"))
        assertEquals("main.nim",main.contentDescription)
        assertFalse(main.isActivated)
        apply("selected")
        assertTrue(checkNotNull(row(tree,"example-main")).isActivated)
        apply("left")
        assertFalse(tree.isAttachedToWindow)
    }

    @Test fun officialVirtualListJumpsInsideNativeWindowWithoutBuilding10000Views(){
        start(16,"virtual-list")
        val rv=widget("p6-virtual") as RecyclerView
        assertEquals("虚拟列表 · 10000 项",rv.contentDescription)
        apply("head-rows")
        val first=widget("record-1")
        assertTrue(rv.adapter!!.itemCount in 1..12)
        assertTrue(rv.canScrollVertically(1))
        tap(widget("p6-virtual-last"))
        apply("jump-end","tail-rows")
        var last=widget("record-10000")
        assertTrue(last.getLocalVisibleRect(Rect()))
        assertFalse(first.isAttachedToWindow)
        assertTrue(rv.adapter!!.itemCount in 1..12)
        apply("hold")
        last=widget("record-10000")
        tap(last)
        apply("refused","release")
        assertFalse(caption("当前选择：record-10000"))
        val tail=widget("record-10000")
        tap(tail)
        apply("selected")
        assertTrue(caption("当前选择：record-10000"))
        tap(widget("p6-virtual-first"))
        apply("jump-start","home-rows")
        assertNotSame(first,widget("record-1"))
        assertFalse(tail.isAttachedToWindow)
        val captured=ActionSink.clicks.size
        tail.performClick()
        assertEquals(captured,ActionSink.clicks.size)
        rv.scrollBy(0,102)
        assertEquals(102.0,ActionSink.offsets.last(),0.01)
        apply("scroll","scroll-rows")
        assertTrue(widget("record-4").getLocalVisibleRect(Rect()))
        assertNull(node("record-10000"))
        assertTrue(rv.adapter!!.itemCount in 1..12)
        apply("left")
        assertFalse(rv.isAttachedToWindow)
        assertEquals(0,rv.adapter!!.itemCount)
    }
}
