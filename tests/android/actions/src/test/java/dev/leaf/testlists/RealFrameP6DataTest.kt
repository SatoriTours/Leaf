package dev.leaf.testlists

import android.graphics.Rect
import android.os.Looper
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.CheckBox
import android.widget.EditText
import android.widget.ListView
import android.widget.ScrollView
import android.widget.TableLayout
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
import java.time.Duration

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="w360dp-h640dp-mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameP6DataTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf:LeafView get()=controller.get().leaf()
    private lateinit var dir:File
    private var width=360
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this) + if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun node(key:String):View?=leaf.all().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun widget(key:String)=checkNotNull(node(key))
    private fun tagged(key:String)=leaf.all().single{it.tag==key}
    private fun caption(value:String)=leaf.all().filterIsInstance<TextView>().single{it.text.toString()==value}
    private fun frame(name:String)=File(dir,"$name.lav").readBytes()
    private fun layout(){
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(width,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(640,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,width,640)
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun apply(vararg names:String){
        for(name in names){leaf.stageNative(frame(name));leaf.applyNative()}
        layout()
    }
    private fun start(abi:Int,demo:String){
        val frames=File(checkNotNull(System.getenv("LEAF_P6_DATA_FRAMES")))
        dir=File(frames,"$abi-$demo")
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private var downTime=100L
    private fun key(code:Int){
        val now=downTime
        downTime+=50
        leaf.dispatchKeyEvent(KeyEvent(now,now,KeyEvent.ACTION_DOWN,code,0))
        leaf.dispatchKeyEvent(KeyEvent(now,now+1,KeyEvent.ACTION_UP,code,0))
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun tap(v:View) {
        val r=Rect()
        assertTrue("not visible: ${v.tag}",v.getLocalVisibleRect(r))
        leaf.offsetDescendantRectToMyCoords(v,r)
        val looper=shadowOf(Looper.getMainLooper())
        val now=android.os.SystemClock.uptimeMillis()
        val down=MotionEvent.obtain(now,now,MotionEvent.ACTION_DOWN,r.exactCenterX(),r.exactCenterY(),0)
        try{assertTrue(leaf.dispatchTouchEvent(down))}finally{down.recycle()}
        looper.idleFor(Duration.ofMillis(150))
        val up=MotionEvent.obtain(now,android.os.SystemClock.uptimeMillis(),MotionEvent.ACTION_UP,
            r.exactCenterX(),r.exactCenterY(),0)
        try{leaf.dispatchTouchEvent(up)}finally{up.recycle()}
        looper.idleFor(Duration.ofMillis(350))
    }
    private fun fact(action:Int,index:Int) {
        val f=ActionSink.dataFacts.last()
        assertEquals(action,f.action)
        assertEquals(index,f.index)
        assertEquals(f.revision,f.binding)
    }

    @Test fun listUsesStockViewportAndAcceptedSelection(){
        start(15,"list")
        val list=widget("items") as ListView
        assertEquals("草稿列表",list.contentDescription)
        assertEquals(42,list.count)
        assertFalse(list.adapter.isEnabled(2))
        assertTrue(list.adapter.getView(40,null,list).contentDescription.toString().contains("草稿 41"))
        tap(tagged("draft-1"))
        fact(0,0)
        assertFalse(tagged("draft-1").isActivated)
        apply("selected","hold")
        assertTrue(tagged("draft-1").isActivated)
        assertTrue(list.requestFocus())
        key(KeyEvent.KEYCODE_DPAD_DOWN)
        fact(0,1)
        key(KeyEvent.KEYCODE_DPAD_DOWN)
        fact(0,3)
        assertEquals(3,list.selectedItemPosition)
        apply("refused")
        assertTrue(tagged("draft-1").isActivated)
        assertEquals(3,list.selectedItemPosition)
        apply("release")
        key(KeyEvent.KEYCODE_ENTER)
        fact(1,3)
        assertTrue(tagged("draft-1").isActivated)
        apply("activated")
        assertTrue(tagged("draft-4").isActivated)
        apply("empty")
        assertEquals(0,list.count)
        apply("single")
        assertEquals(1,list.count)
        val retired=list.getChildAt(0)
        apply("left")
        assertNull(node("items"))
        assertFalse(list.isAttachedToWindow)
        val facts=ActionSink.dataFacts.size
        list.performItemClick(retired,0,0)
        assertEquals(facts,ActionSink.dataFacts.size)
    }

    private fun visiblePage(value:String){
        val v=caption(value)
        val rect=Rect()
        assertTrue(v.getGlobalVisibleRect(rect))
        assertEquals(v.height,rect.height())
        assertEquals(v.width,rect.width())
        val native=v.layout
        assertEquals(value.length,native.getLineEnd(native.lineCount-1))
        assertTrue("summary layout=${native.width}x${native.height} lines=${native.lineCount} view=${v.width}x${v.height} pads=${v.compoundPaddingTop},${v.compoundPaddingBottom}",
            native.height<=v.height-v.compoundPaddingTop-v.compoundPaddingBottom)
        for(line in 0 until native.lineCount){
            assertEquals(0,native.getEllipsisCount(line))
            assertTrue(native.getLineRight(line)-native.getLineLeft(line)<=
                v.width-v.compoundPaddingLeft-v.compoundPaddingRight+1f)
        }
    }

    @Test fun paginationShowsEntireCountAtActualNarrowWidthAndSubmitsByEnter(){
        start(16,"pagination")
        visiblePage("第 1 / 8 页 · 共 23 项")
        width=216
        apply("narrow")
        visiblePage("第 1 / 8 页 · 共 23 项")
        val last=widget("p6-pages-last") as Button
        tap(last)
        apply("last","hold")
        visiblePage("第 8 / 8 页 · 共 23 项")
        val jump=widget("p6-pages-jump") as EditText
        assertTrue(jump.requestFocus())
        jump.setText("3")
        apply("draft")
        key(KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf("3"),ActionSink.submissions)
        apply("refused","release")
        visiblePage("第 8 / 8 页 · 共 23 项")
        key(KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf("3","3"),ActionSink.submissions)
        apply("jumped")
        visiblePage("第 3 / 8 页 · 共 23 项")
        tap(widget("p6-page-shrink"))
        apply("shrunk")
        visiblePage("第 1 / 1 页 · 共 2 项")
        assertFalse(last.isEnabled)
        assertFalse(jump.isEnabled)
    }

    @Test fun nativeTableHeadersCellsAndCheckboxesFollowAcceptedOrder(){
        start(16,"data-table")
        val table=widget("rows") as TableLayout
        assertEquals("设计资产清单",table.contentDescription)
        val sort=tagged("header:size") as Button
        assertTrue(sort.requestFocus())
        key(KeyEvent.KEYCODE_ENTER)
        fact(3,1)
        apply("ascending")
        val tokens=tagged("check:tokens") as CheckBox
        val disabled=tagged("check:draft") as CheckBox
        assertFalse(disabled.isEnabled)
        assertFalse(tokens.isChecked)
        assertEquals("3",(tagged("cell:tokens:size") as TextView).text)
        assertEquals("4",(tagged("cell:draft:size") as TextView).text)
        assertEquals("18",(tagged("cell:theme:size") as TextView).text)
        assertTrue(tagged("row:tokens").top<tagged("row:theme").top)
        val count=ActionSink.dataFacts.size
        disabled.performClick()
        assertEquals(count,ActionSink.dataFacts.size)
        tap(tokens)
        fact(2,0)
        assertFalse(tokens.isChecked)
        apply("checked")
        assertTrue((tagged("check:tokens") as CheckBox).isChecked)
        val viewport=widget("p6-report-viewport") as ScrollView
        viewport.scrollTo(0,viewport.getChildAt(0).height)
        tap(widget("report-pages-next"))
        apply("page2")
        assertFalse(tokens.isAttachedToWindow)
        val afterPage=ActionSink.dataFacts.size
        tokens.performClick()
        assertEquals(afterPage,ActionSink.dataFacts.size)
        val notes=tagged("check:notes") as CheckBox
        viewport.scrollTo(0,0)
        assertTrue(notes.requestFocusFromTouch())
        key(KeyEvent.KEYCODE_SPACE)
        fact(2,0)
        apply("cross-page","hold","refused","release")
        assertTrue((tagged("check:notes") as CheckBox).isChecked)
        tap(tagged("header:size"))
        fact(3,1)
        apply("descending")
        assertEquals("105",(tagged("cell:cover:size") as TextView).text)
        assertTrue(tagged("row:cover").top<tagged("row:icons").top)
        apply("cover","late","filtered")
        assertTrue((tagged("check:tokens") as CheckBox).isChecked)
        assertTrue((tagged("check:theme") as CheckBox).isChecked)
        assertEquals("跨页已选 2 项",caption("跨页已选 2 项").text)
        apply("left")
        assertFalse(table.isAttachedToWindow)
    }
}
