package dev.leaf.testlists

import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.EditText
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
@Config(sdk=[34],qualifiers="w360dp-h700dp-mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameP7Test {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf:LeafView get()=controller.get().leaf()
    private lateinit var dir:File
    private val looper get()=shadowOf(Looper.getMainLooper())
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun View.keyis(key:String)=tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    private fun node(key:String)=leaf.all().singleOrNull{it.keyis(key)}
    private fun widget(key:String)=checkNotNull(node(key))
    private fun View.inner(key:String)=all().single{it.keyis(key)}
    private fun shown(s:String)=leaf.all().filterIsInstance<TextView>().any{s in it.text}
    private fun frame(name:String)=File(dir,"$name.lav").readBytes()
    private fun geometry(){
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(360,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(700,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,360,700)
    }
    private fun apply(vararg names:String){
        for(name in names){leaf.stageNative(frame(name));leaf.applyNative()}
        geometry()
        looper.idle()
    }
    private fun start(abi:Int,demo:String){
        val messages=demo=="message-scroller"
        val key=if(messages)"LEAF_P7_MESSAGE_FRAMES" else "LEAF_P7_DISPLAY_FRAMES"
        dir=File(checkNotNull(System.getenv(key)),if(messages)"$abi" else "$abi-$demo")
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private fun click(key:String){
        val checks=ActionSink.checks.size
        val clicked=widget(key).performClick()
        looper.idle()
        assertTrue("no click or checked fact: $key",clicked || ActionSink.checks.size>checks)
    }

    @Test fun bubbleLanesUsePhysicalAlignmentAndNativeText(){
        start(15,"bubble")
        val incoming=widget("incoming").inner("surface")
        val outgoing=widget("outgoing").inner("surface")
        assertEquals(0,incoming.left)
        assertTrue(outgoing.left>incoming.left)
        assertNotEquals((incoming.background as GradientDrawable).color?.defaultColor,
            (outgoing.background as GradientDrawable).color?.defaultColor)
        assertTrue((outgoing.inner("body") as TextView).lineCount>=2)
        assertTrue(shown("长标题会换行"))
    }

    @Test fun markerNamesItsStatusInActualViews(){
        start(16,"marker")
        assertTrue(shown("创建 · 已完成"))
        assertTrue(shown("校对 · 当前"))
        assertTrue(shown("归档 · 待处理"))
        assertEquals("已完成",widget("created").inner("status-icon").contentDescription)
    }

    @Test fun messagesHaveActualStatusCaptionsAndKeepDirections(){
        start(16,"message")
        val incoming=widget("received").inner("surface")
        val outgoing=widget("response").inner("surface")
        assertEquals(0,incoming.left)
        assertTrue(outgoing.left>0)
        assertTrue(shown("收到 · 林知远 · 10:24 · 已接收"))
        assertTrue(shown("发出 · 我 · 10:26 · 已发送"))
        assertTrue((outgoing.inner("caption") as TextView).currentTextColor!=Color.TRANSPARENT)
    }

    @Test fun questionnaireUsesControlledEditAndExplicitReset(){
        start(16,"questionnaire")
        click("advance-question")
        apply("required")
        assertTrue(shown("请填写此必填问题。"))
        val edit=widget("answer") as EditText
        assertTrue(edit.requestFocus())
        edit.setText("李清")
        assertEquals("李清",ActionSink.inputs.last().value)
        val oldConnection=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        apply("chinese","readonly")
        assertSame(edit,widget("answer"))
        assertEquals("李清",edit.text.toString())
        assertNull(edit.keyListener)
        assertNull(edit.onCreateInputConnection(EditorInfo()))
        assertFalse(oldConnection.commitText("不可写",1))
        assertEquals("李清",edit.text.toString())
        assertFalse(widget("reset-question").isEnabled)
        click("advance-question")
        apply("browse","return","writable")
        assertEquals("李清",(widget("answer") as EditText).text.toString())
        apply("locked")
        assertFalse(widget("answer").isEnabled)
        assertFalse(widget("advance-question").isEnabled)
        apply("unlocked","choice")
        click("option-easy")
        assertTrue(ActionSink.checks.last())
        apply("chosen")
        click("advance-question")
        apply("checks")
        assertFalse(widget("option-external").isEnabled)
        click("option-layout")
        apply("checked","minutes")
        val minutes=widget("answer") as EditText
        minutes.setText("12x")
        assertEquals("12x",ActionSink.inputs.last().value)
        apply("bad-draft")
        click("advance-question")
        apply("invalid")
        assertTrue(shown("整数"))
        minutes.setText("15")
        assertEquals("15",ActionSink.inputs.last().value)
        apply("valid")
        click("p7-refuse")
        apply("hold")
        click("advance-question")
        apply("refused")
        assertTrue(shown("提交被拒绝"))
        assertEquals("15",(widget("answer") as EditText).text.toString())
        apply("armed","release","submitted")
        assertTrue(shown("模型收到 4 个有稳定 ID 的答案"))
        click("reset-question")
        apply("reset")
        assertEquals("",(widget("answer") as EditText).text.toString())
        assertTrue(shown("已明确重置草稿"))
    }

    @Test fun messageScrollerPreservesAnchorAndUsesOneShotTailAndHistory(){
        start(16,"message-scroller")
        val viewport=widget("viewport") as ScrollView
        assertEquals("样例消息",viewport.contentDescription)
        assertFalse(viewport.canScrollVertically(1))
        click("p7-append")
        apply("follow")
        assertFalse(viewport.canScrollVertically(1))
        val bottom=viewport.scrollY
        assertTrue(bottom>0)
        val now=SystemClock.uptimeMillis()
        fun touch(action:Int,y:Float){
            val event=MotionEvent.obtain(now,now+16,action,viewport.width/2f,y,0)
            try{viewport.dispatchTouchEvent(event)}finally{event.recycle()}
        }
        touch(MotionEvent.ACTION_DOWN,20f)
        touch(MotionEvent.ACTION_MOVE,60f)
        touch(MotionEvent.ACTION_MOVE,180f)
        touch(MotionEvent.ACTION_CANCEL,180f)
        assertTrue(viewport.scrollY<bottom)
        viewport.scrollTo(0,0)
        assertEquals(0.0,ActionSink.messageOffsets.last(),0.01)
        val anchor=widget("initial-1").inner("body")
        fun screenY(v:View)=IntArray(2).also(v::getLocationOnScreen)[1]
        val anchored=screenY(anchor)
        click("p7-batch")
        apply("away","ack")
        assertEquals(0,viewport.scrollY)
        assertEquals(listOf(3),ActionSink.messageCounts)
        assertEquals(anchored,screenY(anchor))
        assertTrue(shown("3 条新消息"))
        click("p7-history-refuse")
        apply("hold")
        click("history")
        apply("refused")
        click("p7-history-refuse")
        apply("release")
        click("history")
        apply("loading")
        assertFalse(widget("history").isEnabled)
        click("p7-history-error")
        apply("failed")
        assertTrue(shown("加载失败"))
        click("history")
        assertEquals(listOf(0L,1L,2L),ActionSink.historyFacts)
        apply("retry")
        click("p7-history-ok")
        apply("prepended")
        assertTrue(viewport.scrollY>100)
        assertSame(anchor,widget("initial-1").inner("body"))
        assertEquals(anchored,screenY(anchor))
        assertTrue(anchor.getGlobalVisibleRect(Rect()))
        assertEquals(listOf(3),ActionSink.messageCounts)
        val composer=widget("p7-composer") as EditText
        assertTrue(composer.requestFocus())
        click("tail")
        apply("tail","cleared")
        assertFalse(viewport.canScrollVertically(1))
        assertSame(composer,leaf.findFocus())
        assertEquals(listOf(3,0),ActionSink.messageCounts)
        viewport.scrollTo(0,0)
        val offsets=ActionSink.messageOffsets.size
        val counts=ActionSink.messageCounts.size
        leaf.editorsActiveNative(false)
        viewport.scrollTo(0,100)
        looper.idle()
        assertEquals(offsets,ActionSink.messageOffsets.size)
        assertEquals(counts,ActionSink.messageCounts.size)
        leaf.editorsActiveNative(true)
        apply("same-serial")
        assertEquals(0,viewport.scrollY)
        apply("leave-with-unread","leave-ack")
        assertEquals(listOf(3,0,1),ActionSink.messageCounts)
        assertTrue(shown("1 条新消息"))
        apply("left")
        assertFalse(viewport.isAttachedToWindow)
        viewport.scrollTo(0,80)
        looper.idle()
        assertEquals(counts+1,ActionSink.messageCounts.size)
        apply("reopened")
        val fresh=widget("viewport") as ScrollView
        assertNotSame(viewport,fresh)
        assertFalse(fresh.canScrollVertically(1))
        assertFalse(shown("1 条新消息"))
        assertEquals(counts+1,ActionSink.messageCounts.size)
    }
}
