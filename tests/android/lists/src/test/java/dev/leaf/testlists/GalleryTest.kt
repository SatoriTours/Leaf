package dev.leaf.testlists

import android.view.*
import android.widget.*
import dev.leaf.runtime.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.*
import android.graphics.drawable.ColorDrawable
import android.view.inputmethod.EditorInfo
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],shadows=[InputSink::class],instrumentedPackages=["dev.leaf.runtime"])
class GalleryTest {
    private fun host():LeafView {
        val runtime=LeafRuntime::class.java.getDeclaredConstructor(Long::class.javaPrimitiveType)
            .apply {isAccessible=true}.newInstance(1L)
        return LeafView(RuntimeEnvironment.getApplication(),runtime)
    }
    private fun LeafView.applyFrame(name:String){
        stageNative(File(System.getProperty("leaf.layout.frames"),"$name.lav").readBytes());applyNative()
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap {getChildAt(it).all()} else emptyList()

    private fun bytes(name:String)=File(System.getProperty("leaf.layout.frames"),"$name.lav").readBytes()
    private fun mount(name:String):LeafView=host().also {
        it.bindNative(bytes(name));it.activityMount=1;it.applyFrame(name);it.editorsActiveNative(true)
        InputSink.checks.clear();InputSink.facts.clear();InputSink.clicks.clear()
    }
    @Test fun triStateUsesTypedFactAndRejectRestoresMixed(){
        val root=mount("checkbox-initial")
        val box=root.all().filterIsInstance<CheckBox>().first {it.text.startsWith("半选")}
        box.performClick()
        assertEquals(listOf("tri:0"),InputSink.checks)
        root.editNative(bytes("tri-reject"));assertEquals("部分选中",box.stateDescription)
        assertEquals(1,InputSink.checks.size)
        box.performClick();root.applyFrame("tri-accepted")
        assertEquals("未选中",box.stateDescription)
        box.performClick();assertEquals("tri:1",InputSink.checks.last())
        val switch=root.all().filterIsInstance<Switch>().single()
        switch.performClick();assertEquals("checked:true",InputSink.checks.last())
    }

    @Test fun themeAndRejectedApplyKeepEditorFocusAndSelection(){
        val root=mount("form-initial")
        val edit=root.all().filterIsInstance<EditText>().single()
        assertTrue(edit.requestFocus())
        root.applyFrame("form-error")
        assertEquals("名称不能为空。",edit.error.toString())
        val editable=edit.text
        edit.onCreateInputConnection(EditorInfo())!!.commitText("设计稿",1)
        root.applyFrame("form-edit");edit.setSelection(1,3)
        val light=(root.background as ColorDrawable).color
        root.applyFrame("form-dark")
        assertNotEquals(light,(root.background as ColorDrawable).color)
        assertSame(editable,edit.text);assertTrue(edit.hasFocus())
        assertEquals(1,edit.selectionStart);assertEquals(3,edit.selectionEnd)
        edit.onEditorAction(EditorInfo.IME_ACTION_DONE)
        assertTrue(InputSink.facts.any {it.kind==2 && it.value=="设计稿"})
        root.applyFrame("form-save");assertNull(edit.error)
        edit.setText("更改😀");root.applyFrame("form-modified")
        root.applyFrame("form-cancel");root.editNative(bytes("form-reset-effect"))
        assertEquals("设计稿",edit.text.toString())
        edit.setSelection(1,3)
        root.replayNative(bytes("form-replay"))
        val restored=root.all().filterIsInstance<EditText>().single()
        assertEquals("设计稿",restored.text.toString())
        assertTrue("accepted replay lost editor focus",restored.hasFocus())
        assertEquals(1,restored.selectionStart);assertEquals(3,restored.selectionEnd)
    }

    @Test fun rollbackDoesNotStealFocusBackFromSubmit(){
        val root=mount("form-initial")
        assertTrue(root.all().filterIsInstance<EditText>().single().requestFocus())
        root.applyFrame("form-error")
        val submit=root.all().filterIsInstance<Button>().first {it.text=="提交本地表单"}
        submit.isFocusableInTouchMode=true
        assertTrue(submit.requestFocus())
        root.replayNative(bytes("form-initial"))
        assertFalse(root.all().filterIsInstance<EditText>().single().hasFocus())
    }

    @Test fun navigationClicksTraverseSharedPagesInOneHost(){
        val root=mount("walk-launch")
        val next=root.all().filterIsInstance<Button>().first {it.text=="下一项"}
        val previous=root.all().filterIsInstance<Button>().first {it.text=="上一项"}
        for(page in listOf("start-theme","root","theme","button","input","checkbox","switch","label","form","avatar","icon")){
            val count=InputSink.clicks.size
            (if(page in listOf("start-theme","root"))previous else next).performClick()
            assertEquals(count+1,InputSink.clicks.size)
            root.applyFrame("walk-$page")
            if(page=="input"){
                val e=root.all().filterIsInstance<EditText>().first()
                e.requestFocus();e.onCreateInputConnection(EditorInfo())!!.commitText("保留草稿😀",1)
                root.applyFrame("walk-type")
            }
            if(page in listOf("label","form"))
                assertEquals("保留草稿😀",root.all().filterIsInstance<EditText>().first().text.toString())
        }
        assertFalse(next.isEnabled)
    }

    @Test fun catalogButtonsReachNativeP2AndReturnToTheSameListPage(){
        for(version in listOf(11,12)){
            val steps=File(System.getProperty("leaf.layout.frames"),"route-$version.txt").readLines()
            val root=mount("route-$version-0")
            var index=1
            val visited=mutableSetOf<String>()
            for(step in steps.drop(1)){
                val (key,end)=step.split(' ')
                val button=root.all().filterIsInstance<Button>().single {it.tag.toString().endsWith("/k:${key.toByteArray().size}:$key")}
                assertTrue(key,button.isEnabled)
                val count=InputSink.clicks.size
                button.performClick()
                assertEquals(count+1,InputSink.clicks.size)
                while(index<end.toInt())root.applyFrame("route-$version-${index++}")
                val views=root.all()
                if(key.startsWith("entry-"))visited.add(key)
                when(key){
                    "entry-radio"->assertEquals(listOf(true,false,false),views.filterIsInstance<RadioButton>().map {it.isChecked})
                    "entry-textarea"->assertTrue(views.filterIsInstance<EditText>().first().inputType and 0x20000!=0)
                    "entry-toggle"->assertEquals(2,views.filterIsInstance<ToggleButton>().size)
                    "entry-progress"->assertFalse(views.filterIsInstance<ProgressBar>().single().isIndeterminate)
                    "entry-alert"->assertTrue(views.any {it.accessibilityLiveRegion!=View.ACCESSIBILITY_LIVE_REGION_NONE})
                    "entry-image"->assertEquals(setOf(ImageView.ScaleType.FIT_CENTER,ImageView.ScaleType.CENTER_CROP),
                        views.filterIsInstance<ImageView>().filter {it.drawable!=null}.map {it.scaleType}.toSet())
                    "nav-基础"->assertFalse(views.filterIsInstance<Button>().first {it.text.contains("Accordion")}.isEnabled)
                }
            }
            assertEquals(24,visited.size)
        }
    }

    @Test fun tenPagesMountActualViews(){
        for(version in listOf(9,10))for(page in listOf("root","theme","button","input","checkbox","switch","label","form","avatar","icon")){
            val root=host();root.applyFrame("$page-$version")
            val views=root.all()
            assertTrue(views.filterIsInstance<Button>().any {it.text=="下一项"})
            when(page){
                "input","form","label"->{
                    val edit=views.filterIsInstance<EditText>().first()
                    assertTrue(edit.id!=View.NO_ID)
                    assertEquals(edit.id,views.filterIsInstance<TextView>().first {it.text=="项目名称"}.labelFor)
                    if(page=="input")assertTrue(views.filterIsInstance<EditText>().any {!it.isEnabled})
                }
                "button"->{
                    val b=views.filterIsInstance<Button>()
                    assertNotNull(b.first {it.text=="新建草稿"}.compoundDrawables[0])
                    assertFalse(b.first {it.text=="加载中"}.isEnabled)
                    assertNotNull(b.first {it.contentDescription=="关闭提示"}.foreground)
                }
                "checkbox"->assertTrue(views.filterIsInstance<CheckBox>().any {it.stateDescription=="部分选中"})
                "switch"->assertTrue(views.filterIsInstance<Switch>().any {it.text=="显示通知"})
                "avatar"->{
                    val a=views.filterIsInstance<TextView>().first {it.contentDescription=="山间头像"}
                    assertTrue(a.clipToOutline);assertNotNull(a.foreground)
                    assertEquals("LY",views.filterIsInstance<TextView>().first {it.contentDescription=="Lin Yi"}.text)
                }
                "icon"->assertNotNull(views.first {it.contentDescription=="笔记"}.foreground)
            }
            root.disposeNative()
        }
    }
}
