package dev.leaf.testlists

import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.CompoundButton
import android.widget.EditText
import android.widget.RadioButton
import android.widget.TextView
import androidx.core.view.ViewCompat
import dev.leaf.runtime.LeafView
import java.io.File
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameP5NavigationTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf:LeafView get()=controller.get().leaf()
    private lateinit var dir:File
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
    private fun button(caption:String)=leaf.all().filterIsInstance<Button>().single{it.text==caption}
    private fun frame(name:String)=File(dir,"$name.lav").readBytes()
    private fun layout() {
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(360,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(640,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,360,640)
    }
    private fun apply(vararg names:String){
        for(name in names){leaf.stageNative(frame(name));leaf.applyNative()}
        layout()
    }
    private fun start(abi:Int,demo:String){
        dir=File(checkNotNull(System.getenv("LEAF_P5_NAV_FRAMES")),"$abi-$demo")
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private fun key(code:Int,time:Long=1L){
        assertTrue(leaf.dispatchKeyEvent(KeyEvent(time,time,KeyEvent.ACTION_DOWN,code,0)))
        assertTrue(leaf.dispatchKeyEvent(KeyEvent(time,time+1,KeyEvent.ACTION_UP,code,0)))
    }

    @Test fun stepperNamedRailGuardsJumpsAndKeepsDraftThroughPriorAndNext(){
        start(15,"stepper")
        val rail=widget("steps") as ViewGroup
        assertTrue(rail.contentDescription=="项目创建" || ViewCompat.getAccessibilityPaneTitle(rail)=="项目创建")
        assertEquals(3,rail.childCount)
        val next=widget("step-next") as Button
        val previous=widget("step-prev") as Button
        assertFalse(next.isEnabled)
        assertFalse(previous.isEnabled)
        assertFalse(widget("step-done").isEnabled)
        next.performClick()
        assertTrue(ActionSink.clicks.isEmpty())
        (widget("template-ready") as CompoundButton).performClick()
        apply("ready")
        assertTrue(next.isEnabled)
        val fields=widget("step-fields")
        fields.performClick()
        assertEquals(ActionSink.clicks.last().revision,ActionSink.clicks.last().binding)
        next.performClick()
        apply("fields")
        assertFalse(next.isEnabled)
        val draft=widget("step-draft") as EditText
        draft.setText("原生😀")
        apply("edited")
        assertTrue(next.isEnabled)
        next.performClick()
        apply("done")
        assertTrue(text("完成创建（仅保留内存草稿）：原生😀"))
        assertFalse(draft.isAttachedToWindow)
        fields.isFocusableInTouchMode=true
        assertTrue(fields.requestFocus())
        val count=ActionSink.clicks.size
        key(KeyEvent.KEYCODE_MOVE_HOME)
        assertSame(widget("step-template"),leaf.findFocus())
        assertEquals(count,ActionSink.clicks.size)
        previous.performClick()
        apply("returned")
        assertNotSame(draft,widget("step-draft"))
        assertEquals("原生😀",(widget("step-draft") as EditText).text.toString())
    }

    @Test fun nativeTabsFocusSkipsDisabledAndWaitsForAcceptedSelection(){
        start(16,"tabs")
        val strip=widget("tab-strip") as ViewGroup
        assertEquals(3,strip.childCount)
        assertEquals("项目说明",strip.contentDescription)
        assertEquals("概览",ViewCompat.getAccessibilityPaneTitle(widget("tab-panel-overview")))
        val overview=button("概览")
        val changes=button("改动")
        val blocked=button("说明")
        assertFalse(blocked.isEnabled)
        assertTrue(overview.isSelected)
        assertFalse(changes.isSelected)
        val original=widget("tab-draft") as EditText
        original.setText("页签草稿😀")
        apply("edited","hold")
        assertTrue(overview.requestFocus())
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        assertSame(changes,leaf.findFocus())
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        assertSame(overview,leaf.findFocus())
        assertTrue(ActionSink.tabs.isEmpty())
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        key(KeyEvent.KEYCODE_ENTER,2)
        assertEquals(listOf(1),ActionSink.tabs.map{it.index})
        assertTrue(ActionSink.clicks.isEmpty())
        assertTrue(overview.isSelected)
        apply("refused")
        assertSame(original,node("tab-draft"))
        assertSame(changes,leaf.findFocus())
        apply("release")
        key(KeyEvent.KEYCODE_SPACE,3)
        apply("changes")
        assertTrue(changes.isSelected)
        assertFalse(overview.isSelected)
        assertFalse(original.isAttachedToWindow)
        assertNull(node("tab-draft"))
        assertTrue(text("本轮增添窗口布局和键盘导航。"))
        key(KeyEvent.KEYCODE_DPAD_LEFT)
        key(KeyEvent.KEYCODE_ENTER,4)
        apply("returned")
        assertTrue(overview.isSelected)
        assertEquals("页签草稿😀",(widget("tab-draft") as EditText).text.toString())
        assertNotSame(original,widget("tab-draft"))
        assertEquals(listOf(1,1,0),ActionSink.tabs.map{it.index})
    }

    @Test fun sidebarReusesNamedGroupsAndNativeRadioAndUnmounts(){
        start(15,"sidebar")
        val group=widget("p5-sidebar")
        val components=widget("components") as RadioButton
        val settings=widget("settings") as RadioButton
        assertEquals("工作区栏目",group.contentDescription)
        assertTrue(text("设计工作区"))
        components.performClick()
        apply("components")
        assertTrue(components.isChecked)
        assertTrue(text("当前栏目：组件；可浏览控件实例。"))
        settings.performClick()
        apply("settings")
        assertTrue(settings.isChecked)
        widget("toggle-sidebar").performClick()
        apply("hidden")
        assertFalse(settings.isAttachedToWindow)
        assertNull(node("settings"))
        widget("toggle-sidebar").performClick()
        apply("shown")
        val restored=widget("settings") as RadioButton
        assertNotSame(settings,restored)
        assertTrue(restored.isChecked)
    }

    @Test fun settingsValidatesAppliesResetsAndCancelsActualModels(){
        start(16,"settings")
        val input=widget("density-edit") as EditText
        val applyButton=widget("settings-apply")
        val cancel=widget("settings-cancel")
        input.setText("坏值")
        apply("bad")
        applyButton.performClick()
        apply("error")
        assertTrue(text("密度只能是「标准」或「紧凑」。"))
        cancel.performClick()
        apply("cancelled")
        assertEquals("标准",input.text.toString())
        input.setText("紧凑")
        apply("compact")
        applyButton.performClick()
        apply("saved")
        assertTrue(text("已应用内存状态：紧凑 · 已开启提醒"))
        (widget("notification") as RadioButton).performClick()
        apply("notifications")
        val notify=widget("notify-setting") as CompoundButton
        notify.performClick()
        apply("notify-off")
        applyButton.performClick()
        apply("notify-saved")
        assertTrue(text("已应用内存状态：紧凑 · 已关闭提醒"))
        widget("settings-reset").performClick()
        apply("defaults")
        assertTrue(notify.isChecked)
        cancel.performClick()
        apply("defaults-cancelled")
        assertFalse(notify.isChecked)
        (widget("appearance") as RadioButton).performClick()
        apply("appearance")
        assertEquals("紧凑",(widget("density-edit") as EditText).text.toString())
    }
}
