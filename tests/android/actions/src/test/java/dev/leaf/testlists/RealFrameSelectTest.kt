package dev.leaf.testlists

import android.graphics.Rect
import android.os.Looper
import android.os.SystemClock
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.EditText
import android.widget.TextView
import android.widget.ListView
import dev.leaf.runtime.LeafView
import dev.leaf.runtime.LeafActivity
import org.robolectric.shadows.ShadowDialog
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
class RealFrameSelectTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private lateinit var dir:File
    private val leaf:LeafView get()=controller.get().leaf()
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun node(key:String)=leaf.all().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun widget(key:String)=checkNotNull(node(key))
    private fun frame(name:String,i:Int=0)=File(dir,"$name-$i.lav").readBytes()
    private fun apply(name:String){
        repeat(File(dir,"$name.count").readText().toInt()){i->
            leaf.stageNative(frame(name,i));leaf.applyNative()
        }
        File(dir,"$name.effects").takeIf{it.exists()}?.let { index->
            repeat(index.readText().toInt()){i->leaf.editNative(frame("$name-edit",i))}
        }
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(360,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(700,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,360,700)
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun start(abi:Int,demo:String){
        dir=File(checkNotNull(System.getenv("LEAF_SELECT_FRAMES")),"$abi-$demo")
        controller=Robolectric.buildActivity(BackTestActivity::class.java).create().start().postCreate(null).visible()
        controller.get().mountNow()
        controller.windowFocusChanged(true)
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private fun label(value:String)=leaf.all().filterIsInstance<TextView>().single{it.text.toString()==value}
    private fun key(code:Int,modifier:Int=0){
        val now=SystemClock.uptimeMillis()
        leaf.dispatchKeyEvent(KeyEvent(now,now,KeyEvent.ACTION_DOWN,code,0,modifier))
        leaf.dispatchKeyEvent(KeyEvent(now,now+1,KeyEvent.ACTION_UP,code,0,modifier))
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun type(edit:EditText,value:String,name:String){
        val connection=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        val before=ActionSink.inputs.size
        edit.selectAll()
        assertTrue(connection.commitText(value,1))
        assertEquals(before+1,ActionSink.inputs.size)
        assertEquals(value,ActionSink.inputs.last().value)
        apply(name)
    }
    private fun click(key:String,name:String){
        val checks=ActionSink.checks.size
        val clicked=widget(key).performClick()
        assertTrue(clicked || ActionSink.checks.size==checks+1)
        apply(name)
    }
    private fun EditText.value(s:String)=assertEquals(s,text.toString())

    private fun tap(target:View?=null,mouse:Boolean=false) {
        val recipient=if(mouse && target is Button)target else if(mouse && target?.parent is ListView)
            target.parent as ListView else leaf
        val r=if(target==null)Rect(349,599,351,601) else Rect(0,0,target.width,target.height).also{
            if(recipient!==target)(recipient as ViewGroup).offsetDescendantRectToMyCoords(target,it)
        }
        val now=SystemClock.uptimeMillis()
        for((i,kind) in listOf(MotionEvent.ACTION_DOWN,MotionEvent.ACTION_UP).withIndex()){
            val props=MotionEvent.PointerProperties().apply{
                id=0
                toolType=if(mouse)MotionEvent.TOOL_TYPE_MOUSE else MotionEvent.TOOL_TYPE_FINGER
            }
            val coordinate=MotionEvent.PointerCoords().apply{
                x=r.exactCenterX();y=r.exactCenterY();pressure=1f;size=1f
            }
            val source=if(mouse)InputDevice.SOURCE_MOUSE else InputDevice.SOURCE_TOUCHSCREEN
            val buttons=if(mouse && kind==MotionEvent.ACTION_DOWN)MotionEvent.BUTTON_PRIMARY else 0
            val event=MotionEvent.obtain(now,now+i,kind,1,arrayOf(props),arrayOf(coordinate),
                0,buttons,1f,1f,0,0,source,0)
            try{recipient.dispatchTouchEvent(event)}finally{event.recycle()}
        }
        shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(180))
    }

    private fun list()=widget("choice-list") as ListView
    private fun row(list:ListView,i:Int)=list.adapter.getView(i,null,list) as TextView
    private fun liveRow(list:ListView,i:Int)=list.getChildAt(i-list.firstVisiblePosition)
    private fun accepted(list:ListView)= (0 until list.count).filter{row(list,it).createAccessibilityNodeInfo().isSelected}
    private fun panel(list:ListView)=generateSequence<View>(list){it.parent as? View}.first{it is LeafView}
    private fun bounds(trigger:View,list:ListView){
        val frame=panel(list)
        val anchor=Rect(0,0,trigger.width,trigger.height)
        leaf.offsetDescendantRectToMyCoords(trigger,anchor)
        assertEquals(anchor.bottom+4,frame.top)
        assertEquals(trigger.width,frame.width)
        assertTrue(frame.left>=16 && frame.right<=344 && frame.bottom<=684)
        assertFalse(ShadowDialog.getLatestDialog()?.isShowing==true)
    }

    @Test fun selectProjectsAnAnchoredNativeListAndCommitsOnlyAnAcceptedKey(){
        start(15,"select")
        val trigger=widget("workspace-trigger") as Button
        assertEquals("工作区: 请选择工作区",trigger.contentDescription)
        assertNotNull(trigger.compoundDrawablesRelative[2])
        assertNull(node("choice-list"))
        tap(trigger,mouse=true)
        assertEquals(listOf(0),ActionSink.popovers.map{it.cause})
        apply("opened")
        val list=list()
        bounds(trigger,list)
        assertSame(list,leaf.findFocus())
        assertEquals(4,list.count)
        assertTrue(accepted(list).isEmpty())
        assertFalse(row(list,3).createAccessibilityNodeInfo().isEnabled)
        tap(liveRow(list,3))
        assertTrue(ActionSink.selectChoices.isEmpty())
        repeat(4){key(KeyEvent.KEYCODE_DPAD_DOWN)} // dev, review, design (skip archive), dev
        key(KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf("dev"),ActionSink.selectChoices)
        assertEquals("请选择工作区",trigger.text.toString())
        apply("picked")
        assertNull(node("choice-list"))
        assertEquals("开发",trigger.text.toString())
        assertSame(trigger,leaf.findFocus())

        click("p3-accept","refuse-mode")
        tap(trigger)
        apply("reopen")
        val second=list()
        assertEquals(listOf(1),accepted(second))
        tap(liveRow(second,2))
        assertEquals("review",ActionSink.selectChoices.last())
        apply("refused")
        assertSame(second,list())
        assertEquals(listOf(1),accepted(second))
        assertEquals("工作区: 开发",trigger.contentDescription)
        key(KeyEvent.KEYCODE_ESCAPE)
        assertEquals(1,ActionSink.popovers.last().cause)
        apply("escape")
        assertSame(trigger,leaf.findFocus())
        assertFalse(second.isAttachedToWindow)
        val before=ActionSink.selectChoices.size
        second.performItemClick(row(second,0),0,0)
        assertEquals(before,ActionSink.selectChoices.size)
        click("directory-back","left")
        assertNull(node("p3-select"))
    }

    @Test fun comboboxFiltersChineseAndKeepsQueryCursorOnRejectionWithoutStealing(){
        start(16,"combobox")
        val edit=widget("query") as EditText
        val trigger=widget("show-options") as Button
        assertEquals("显示或隐藏选项：常用办公地",trigger.contentDescription)
        assertNotNull(trigger.compoundDrawablesRelative[2])
        assertEquals(edit.id,label("常用办公地").labelFor)
        assertTrue(edit.requestFocusFromTouch())
        val old=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        tap(trigger)
        apply("all")
        var list=list()
        bounds(trigger,list)
        assertSame(edit,leaf.findFocus())
        assertEquals(10,list.count)
        assertTrue(list.height<320)
        assertFalse(row(list,2).isEnabled)
        tap(liveRow(list,1),mouse=true)
        assertEquals(listOf("sh"),ActionSink.selectChoices)
        apply("first")
        assertNull(node("choice-list"))
        assertSame(edit,leaf.findFocus())
        edit.value("上海")
        assertFalse(old.commitText("过期",1))

        click("p3-accept","refuse-mode")
        assertTrue(edit.requestFocusFromTouch())
        val composition=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        edit.selectAll()
        assertTrue(composition.setComposingText("杭",1))
        assertEquals(1,ActionSink.inputs.last().phase)
        apply("composing")
        assertNull(node("choice-list"))
        assertTrue(composition.finishComposingText())
        assertEquals(4,ActionSink.inputs.last().phase)
        apply("filtered")
        list=list()
        assertEquals(1,list.count)
        assertEquals("杭州",row(list,0).text.toString())
        assertTrue(label("当前办公地：sh").isShown)
        assertTrue(accepted(list).isEmpty())
        assertSame(edit,leaf.findFocus())
        edit.selectAll()
        assertTrue(composition.setComposingText("杭州",1))
        apply("composing-open")
        val duringComposition=ActionSink.selectChoices.size
        tap(liveRow(list,0))
        assertEquals(duringComposition,ActionSink.selectChoices.size)
        assertTrue(composition.setComposingText("杭",1))
        assertTrue(composition.finishComposingText())
        apply("restored-query")
        edit.setSelection(1)
        val fromFiltered=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        tap(liveRow(list,0))
        assertEquals("hz",ActionSink.selectChoices.last())
        apply("refused")
        assertSame(edit,leaf.findFocus())
        assertEquals(1,edit.selectionStart)
        assertEquals(1,edit.selectionEnd)
        edit.value("杭")
        assertTrue(label("当前办公地：sh").isShown)
        val n=ActionSink.inputs.size
        assertTrue(fromFiltered.commitText("州",1))
        assertEquals(n+1,ActionSink.inputs.size)
        assertEquals("杭州",ActionSink.inputs.last().value)
        apply("continued")
        assertSame(edit,leaf.findFocus())
        key(KeyEvent.KEYCODE_MOVE_HOME)
        assertEquals(0,edit.selectionStart)

        val outside=widget("directory-back")
        assertTrue(outside.requestFocusFromTouch())
        tap(liveRow(list(),0))
        apply("refused-away")
        assertSame(outside,leaf.findFocus())
        assertTrue(label("当前办公地：sh").isShown)
        assertTrue(edit.requestFocusFromTouch())
        type(edit,"不存在","empty")
        assertFalse(row(list(),0).isEnabled)
        assertEquals("没有匹配选项",row(list(),0).text.toString())
        val beforeEmpty=ActionSink.selectChoices.size
        key(KeyEvent.KEYCODE_ENTER)
        assertEquals(beforeEmpty,ActionSink.selectChoices.size)
        tap()
        assertEquals(2,ActionSink.popovers.last().cause)
        apply("outside")
        assertNull(node("choice-list"))

        click("p3-accept","accept-mode")
        assertTrue(edit.requestFocusFromTouch())
        type(edit,"深","shenzhen")
        val beforePick=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        key(KeyEvent.KEYCODE_DPAD_DOWN)
        key(KeyEvent.KEYCODE_ENTER)
        assertEquals("sz",ActionSink.selectChoices.last())
        apply("picked")
        edit.value("深圳")
        assertSame(edit,leaf.findFocus())
        assertFalse(beforePick.commitText("过期",1))
        assertNull(node("choice-list"))

        val activity=controller.get()
        val owner=LeafActivity::class.java
        owner.getDeclaredField("resumed").apply{isAccessible=true}.setBoolean(activity,true)
        tap(trigger)
        apply("reopen")
        val target=checkNotNull(leaf.popoverBackTarget())
        val dismissals=ActionSink.popovers.size
        leaf.imeVisibleForPopover={true}
        key(KeyEvent.KEYCODE_ESCAPE)
        assertFalse(leaf.dismissPopoverFromBack(target))
        assertEquals(dismissals,ActionSink.popovers.size)
        leaf.imeVisibleForPopover={false}
        val generation=owner.getDeclaredField("activeRegistration").apply{isAccessible=true}.getLong(activity)
        assertTrue(generation>0)
        owner.getDeclaredMethod("beginBackGesture",Long::class.javaPrimitiveType).apply{isAccessible=true}
            .invoke(activity,generation)
        owner.getDeclaredMethod("invokeBackGesture",Long::class.javaPrimitiveType,Boolean::class.javaPrimitiveType)
            .apply{isAccessible=true}.invoke(activity,generation,false)
        assertEquals(6,ActionSink.popovers.last().cause)
        assertTrue(ActionSink.backPhases.isEmpty())
        apply("back")
        click("clear-choice","clear")
        edit.value("")
        assertTrue(label("尚未选择城市").isShown)
        val detached=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        click("directory-back","left")
        assertNull(node("p3-combo"))
        assertFalse(detached.commitText("离页",1))
    }
}
