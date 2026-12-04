package dev.leaf.testlists

import android.app.Activity
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.ListView
import android.widget.TextView
import dev.leaf.runtime.LeafRuntime
import dev.leaf.runtime.LeafView
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config

// Consumes frames produced by the real Nim owner (tests/nim/test_android_actions).
// Positives use production bytes; the local encoder in ActionMenuTest only
// covers invalid/negative cases. No device or JNI library is used.
@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],
    instrumentedPackages=["dev.leaf.runtime"])
class RealFrameActionTest {
    private val root=File(System.getenv("LEAF_ACTION_FRAMES")
        ?: error("LEAF_ACTION_FRAMES is not set"))
    private lateinit var controller:ActivityController<Activity>
    private lateinit var activity:Activity
    private lateinit var view:LeafView
    private lateinit var dir:File

    @After fun tearDown() {
        if(::view.isInitialized)view.disposeNative()
        if(::controller.isInitialized)controller.pause().stop().destroy()
    }
    private fun layoutWindow() {
        val exact={n:Int->View.MeasureSpec.makeMeasureSpec(n,View.MeasureSpec.EXACTLY)}
        val decor=activity.window.decorView
        decor.measure(exact(360),exact(640))
        decor.layout(0,0,360,640)
    }
    private fun scenario(name:String) {
        dir=File(root,name)
        val batches=File(dir,"batches.txt").readLines().filter {it.isNotBlank()}
        controller=Robolectric.buildActivity(Activity::class.java).setup()
        activity=controller.get()
        val runtime=LeafRuntime::class.java.getDeclaredConstructor(Long::class.javaPrimitiveType)
            .apply {isAccessible=true}.newInstance(1L)
        view=LeafView(activity,runtime)
        activity.setContentView(view)
        layoutWindow()
        val first=File(dir,batches.first()+".lav").readBytes()
        view.bindNative(first)
        view.activityMount=1L
        ActionSink.reset()
        view.stageNative(first);view.applyNative();layoutWindow()
        for(label in batches.drop(1)) {
            view.stageNative(File(dir,label+".lav").readBytes())
            view.applyNative();layoutWindow()
        }
    }
    private fun apply(name:String) {
        view.stageNative(File(dir,name+".lav").readBytes())
        view.applyNative();layoutWindow()
    }
    private fun View.all():List<View> = listOf(this) + if(this is ViewGroup)
        (0 until childCount).flatMap {getChildAt(it).all()} else emptyList()
    private fun button(key:String)=view.all().singleOrNull {
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    } as? Button ?: error("missing button $key")
    private fun popupRows():ListView {
        val window=shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow
        assertNotNull(window);assertTrue(window!!.isShowing)
        return window.contentView as ListView
    }
    private fun clickRow(index:Int) {
        val list=popupRows()
        list.performItemClick(list.adapter.getView(index,null,list),index,list.adapter.getItemId(index))
    }
    private fun texts():String {
        val out=StringBuilder()
        fun walk(v:View) {
            if(v is TextView)out.append(v.text).append('\n')
            if(v is ViewGroup)for(i in 0 until v.childCount)walk(v.getChildAt(i))
        }
        walk(view);return out.toString()
    }
    private fun clickMenuTrigger(command:String="menu-command") {
        button("p4-menu").performClick()
        view.menuNative(File(dir,command+".lav").readBytes())
    }
    private fun generationOf(command:String):Long =
        ByteBuffer.wrap(File(dir,command+".lav").readBytes()).order(ByteOrder.LITTLE_ENDIAN).getLong(4)
    private fun realMenu(name:String) {
        scenario(name)
        assertTrue(ActionSink.menus.isEmpty())
        clickMenuTrigger()
        assertEquals(1,ActionSink.menus.size)
        // Same frame, same trigger: the owner confirms a second generation.
        clickMenuTrigger("menu-command-2")
        assertEquals(2,ActionSink.menus.size)
        assertTrue(ActionSink.clicks.isEmpty())
        val second=generationOf("menu-command-2")
        assertNotEquals(generationOf("menu-command"),second)
        assertEquals(4,popupRows().adapter.count)
        assertFalse(popupRows().adapter.isEnabled(3))
        clickRow(0)
        assertEquals("pin",ActionSink.actions.single().id)
        assertEquals(second,ActionSink.actions.single().generation)
        assertFalse(shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow.isShowing)
        apply("after-pin")
        assertTrue(texts().contains("pin"))
        // Pause boundary: close the live popup, then a new open after resume.
        clickMenuTrigger("menu-command-3")
        assertEquals(3,ActionSink.menus.size)
        val pausedRows=popupRows()
        view.dismissActionMenu()
        assertFalse(shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow.isShowing)
        pausedRows.performItemClick(pausedRows.adapter.getView(0,null,pausedRows),0,
            pausedRows.adapter.getItemId(0))
        assertEquals(1,ActionSink.actions.size)
        clickMenuTrigger("menu-command-4")
        assertEquals(4,ActionSink.menus.size)
        clickRow(1)
        assertEquals(listOf("pin","copy"),ActionSink.actions.map {it.id})
        assertEquals(generationOf("menu-command-4"),ActionSink.actions[1].generation)
    }

    @Test fun abi15RealMenuFrames() {realMenu("v15")}
    @Test fun abi16RealMenuFrames() {realMenu("v16")}

    @Test fun abi16RealDropdownFrames() {
        scenario("v16-dropdown")
        button("primary-action").performClick()
        assertEquals(1,ActionSink.clicks.size)
        assertTrue(ActionSink.menus.isEmpty())
        apply("after-primary")
        assertTrue(texts().contains("save"))
        button("menu-action").performClick()
        assertEquals(1,ActionSink.menus.size)
        view.menuNative(File(dir,"menu-command.lav").readBytes())
        clickRow(1) // copy
        assertEquals("copy",ActionSink.actions.single().id)
        assertEquals(generationOf("menu-command"),ActionSink.actions.single().generation)
        apply("after-copy")
        assertTrue(texts().contains("copy"))
    }

    @Test fun abi12RealFrameHasNoMenuRole() {
        scenario("v12")
        val entryActions=button("entry-accordion")
        assertFalse(entryActions.isEnabled)
        assertTrue(entryActions.text.contains("未接通"))
        button("entry-alert").performClick()
        assertEquals(1,ActionSink.clicks.size)
        assertTrue(ActionSink.menus.isEmpty())
        assertNull(view.findViewWithTag("p4-menu"))
    }
}
