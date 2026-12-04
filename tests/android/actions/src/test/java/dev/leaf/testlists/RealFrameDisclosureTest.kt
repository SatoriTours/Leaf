package dev.leaf.testlists

import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import android.widget.CompoundButton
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
class RealFrameDisclosureTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf:LeafView get()=controller.get().leaf()
    private lateinit var dir:File
    private val frames get()=File(checkNotNull(System.getenv("LEAF_DISCLOSURE_FRAMES")))

    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this) + if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun label(title:String):TextView =
        leaf.all().filterIsInstance<TextView>().single{it.text.toString()==title}
    private fun node(key:String):View?=leaf.all().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun contains(title:String)=leaf.all().filterIsInstance<TextView>().any{it.text.toString()==title}
    private fun layout(){
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(360,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(640,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,360,640)
    }
    private fun apply(vararg names:String) {
        for(name in names){
            leaf.stageNative(File(dir,"$name.lav").readBytes());leaf.applyNative()
        }
        layout()
    }
    private fun host(initial:ByteArray) {
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(initial)
        leaf.editorsActiveNative(true)
        ActionSink.reset()
    }
    private fun start(abi:Int,demo:String) {
        dir=File(frames,"$abi-$demo")
        host(File(dir,"directory.lav").readBytes())
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private fun press(v:View,key:Int,down:Long=1L) {
        assertTrue(v.dispatchKeyEvent(KeyEvent(down,down,KeyEvent.ACTION_DOWN,key,0)))
        assertTrue(v.dispatchKeyEvent(KeyEvent(down,down+1,KeyEvent.ACTION_UP,key,0)))
    }
    private fun state(v:CompoundButton,expanded:Boolean) {
        val info=v.createAccessibilityNodeInfo()
        assertEquals(Button::class.java.name,info.className.toString())
        assertFalse(info.isCheckable)
        assertEquals(if(expanded)"已展开" else "已折叠",ViewCompat.getStateDescription(v).toString())
        val action=if(expanded)AccessibilityNodeInfo.AccessibilityAction.ACTION_COLLAPSE
            else AccessibilityNodeInfo.AccessibilityAction.ACTION_EXPAND
        assertEquals(v.isEnabled,info.actionList.contains(action))
        assertEquals(expanded,v.isChecked)
    }

    @Test fun accordionKeysAndAccessibilityRequestAcceptedExclusiveSections() {
        start(15,"accordion")
        val sizes=label("尺寸规则") as CompoundButton
        val colors=label("颜色规则") as CompoundButton
        val other=label("布局规则") as CompoundButton
        val oldBody=label("默认控件高 34 DIP。")
        state(sizes,true);state(colors,false)
        assertTrue(colors.requestFocus())
        press(colors,KeyEvent.KEYCODE_DPAD_RIGHT)
        assertEquals(listOf(true),ActionSink.checks)
        assertTrue(ActionSink.clicks.isEmpty())
        state(colors,false)
        apply("colors","hold")
        state(sizes,false);state(colors,true)
        assertFalse(contains("默认控件高 34 DIP。"))
        assertFalse(oldBody.isAttachedToWindow)
        assertTrue(contains("强调色用于主要动作与选择。"))
        assertTrue(other.requestFocus())
        press(other,KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf(true,true),ActionSink.checks)
        apply("refused")
        state(other,false);state(colors,true)
        assertSame(other,leaf.findFocus())
        apply("release")
        assertTrue(colors.requestFocus())
        press(colors,KeyEvent.KEYCODE_DPAD_LEFT,3)
        assertEquals(false,ActionSink.checks.last())
        apply("folded")
        state(colors,false)
        val expand=AccessibilityNodeInfo.AccessibilityAction.ACTION_EXPAND.id
        assertTrue(sizes.performAccessibilityAction(expand,null))
        state(sizes,false)
        apply("reopened")
        state(sizes,true)
        assertTrue(contains("默认控件高 34 DIP。"))
    }

    @Test fun collapsibleRemovesFocusedBodyAndRejectsRetiredNativeButtonFacts() {
        start(16,"collapsible")
        val trigger=label("高级选项") as CompoundButton
        state(trigger,false)
        assertNull(node("line-numbers"))
        assertTrue(trigger.performClick())
        state(trigger,false)
        apply("opened")
        state(trigger,true)
        val old=node("line-numbers") as CompoundButton
        old.isFocusableInTouchMode=true
        assertTrue(old.requestFocus())
        old.performClick()
        apply("checked","hold")
        assertTrue(old.isChecked)
        val collapse=AccessibilityNodeInfo.AccessibilityAction.ACTION_COLLAPSE.id
        assertTrue(trigger.performAccessibilityAction(collapse,null))
        apply("refused")
        assertSame(old,node("line-numbers"))
        assertSame(old,leaf.findFocus())
        state(trigger,true)
        apply("release")
        assertTrue(trigger.performAccessibilityAction(collapse,null))
        apply("folded")
        state(trigger,false)
        assertNull(node("line-numbers"))
        assertFalse(old.isAttachedToWindow)
        assertSame(trigger,leaf.findFocus())
        val facts=ActionSink.checks.size
        old.performClick()
        assertEquals(facts,ActionSink.checks.size)
        press(trigger,KeyEvent.KEYCODE_SPACE)
        apply("reopened")
        val fresh=node("line-numbers") as CompoundButton
        assertNotSame(old,fresh)
        assertTrue(fresh.isChecked)
        apply("unchecked","left")
        assertNull(node("line-numbers"))
        assertFalse(trigger.isAttachedToWindow)
    }

    @Test fun disabledNativeDisclosureOffersNoExpandAction() {
        dir=frames
        host(File(dir,"disabled.lav").readBytes())
        apply("disabled")
        val button=label("锁定折叠区") as CompoundButton
        assertFalse(button.isEnabled)
        state(button,false)
        assertFalse(button.performAccessibilityAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_EXPAND.id,null))
        button.performClick()
        assertTrue(ActionSink.checks.isEmpty())
        assertFalse(contains("不可触达"))
    }
}
