package dev.leaf.testlists

import android.graphics.Rect
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.EditText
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
class RealFrameNamedInputsTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private lateinit var dir:File
    private val leaf:LeafView get()=controller.get().leaf()
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun widget(key:String)=leaf.all().single{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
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
        dir=File(checkNotNull(System.getenv("LEAF_STRUCTURED_FRAMES")),"$abi-$demo")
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
    private fun focused(edit:EditText,caption:String){
        val label=label(caption)
        assertEquals(edit.id,label.labelFor)
        for(action in listOf(MotionEvent.ACTION_DOWN,MotionEvent.ACTION_UP)){
            val now=SystemClock.uptimeMillis()
            val event=MotionEvent.obtain(now,now,action,label.width/2f,label.height/2f,0)
            try {assertTrue(label.dispatchTouchEvent(event))} finally{event.recycle()}
        }
        shadowOf(Looper.getMainLooper()).idle()
        assertSame(edit,leaf.findFocus())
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

    @Test fun numberShowsAcceptedValuesAndRealLabelFocus(){
        start(15,"number-input")
        val edit=widget("value") as EditText
        edit.value("3")
        focused(edit,"副本数量")
        val plus=widget("increment")
        val minus=widget("decrement")
        for(view in listOf(plus,minus)){
            val r=Rect()
            assertTrue(view.getGlobalVisibleRect(r))
            assertEquals("full visible step button",view.width,r.width())
            assertTrue(r.width()>0)
        }
        key(KeyEvent.KEYCODE_DPAD_UP)
        assertEquals(listOf(1),ActionSink.structuredKeys)
        edit.value("3")
        apply("key-up")
        edit.value("4")
        click("increment","plus")
        edit.value("5")
        type(edit,"99","invalid")
        assertNotNull(edit.error)
        key(KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf(1,0),ActionSink.structuredKeys)
        apply("invalid-enter")
        edit.value("99")
        key(KeyEvent.KEYCODE_MOVE_END,KeyEvent.META_CTRL_ON)
        apply("max")
        edit.value("10")
        assertNull(edit.error)
        assertFalse(plus.isEnabled)
        key(KeyEvent.KEYCODE_MOVE_HOME,KeyEvent.META_CTRL_ON)
        apply("min")
        edit.value("0")
        assertFalse(minus.isEnabled)
        click("p3-accept","reject")
        key(KeyEvent.KEYCODE_DPAD_UP)
        apply("refused")
        edit.value("0")
        click("p3-accept","accept")
        click("increment","after-refusal")
        edit.value("1")
    }

    @Test fun timeUsesSharedValidationStepsAndReadOnlyConnection(){
        start(16,"time-field")
        val edit=widget("time-edit") as EditText
        focused(edit,"提醒时间")
        type(edit,"25:72","invalid")
        assertNotNull(edit.error)
        val connection=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        assertTrue(connection.performEditorAction(EditorInfo.IME_ACTION_DONE))
        assertEquals(listOf(0),ActionSink.structuredKeys)
        apply("invalid-enter")
        edit.value("25:72")
        key(KeyEvent.KEYCODE_DPAD_UP)
        apply("time-up")
        edit.value("09:45")
        type(edit,"23:55","late")
        key(KeyEvent.KEYCODE_DPAD_UP)
        apply("clamped")
        edit.value("23:59")
        click("p3-read-only","read-only")
        assertTrue(edit.isEnabled && edit.isFocusable)
        assertFalse(edit.isCursorVisible)
        assertFalse(widget("14:30").isEnabled)
        assertFalse(connection.commitText("11:11",1))
        assertNull(edit.onCreateInputConnection(EditorInfo()))
        val keys=ActionSink.structuredKeys.toList()
        key(KeyEvent.KEYCODE_DPAD_DOWN)
        assertEquals(keys,ActionSink.structuredKeys)
        click("p3-read-only","writeable")
        val beforeDisable=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        assertFalse(connection.commitText("11:11",1))
        click("p3-disabled","disabled")
        assertFalse(edit.isEnabled)
        assertFalse(widget("14:30").isEnabled)
        assertNull(edit.onCreateInputConnection(EditorInfo()))
        click("p3-disabled","enabled")
        assertFalse(beforeDisable.commitText("11:11",1))
        click("14:30","preset")
        edit.value("14:30")
    }

    @Test fun sixLocalOtpDigitsClearAndNeverDoubleNotify(){
        start(16,"otp-input")
        val edit=widget("otp-edit") as EditText
        focused(edit,"六位验证码")
        edit.value("27")
        type(edit,"27q","invalid")
        edit.value("27")
        assertNotNull(edit.error)
        type(edit,"271828","complete")
        edit.value("271828")
        assertNull(edit.error)
        assertTrue(label("已填满 6 位（未验证）· 完整输入通知 1").isShown)
        type(edit,"271828","duplicate")
        assertTrue(label("已填满 6 位（未验证）· 完整输入通知 1").isShown)
        type(edit,"","clear")
        edit.value("")
        click("p3-accept","reject")
        type(edit,"123456","refused")
        edit.value("")
        key(KeyEvent.KEYCODE_ENTER)
        assertTrue(ActionSink.structuredKeys.isEmpty())
        click("p3-accept","accept")
        type(edit,"000123","second")
        edit.value("000123")
        assertTrue(label("已填满 6 位（未验证）· 完整输入通知 2").isShown)
    }
}
