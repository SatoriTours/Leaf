package dev.leaf.testlists

import android.app.Activity
import android.graphics.Insets
import android.graphics.Rect
import android.view.View
import android.view.WindowInsets
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.TextView
import dev.leaf.runtime.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[InputSink::class],instrumentedPackages=["dev.leaf.runtime"])
class ImeViewportTest {
    private var versionSuffix=""
    private fun bytes(name:String)=File(System.getProperty("leaf.layout.frames"),"ime-$name$versionSuffix.lav").readBytes()
    private fun layout(v:View,height:Int){
        fun exact(n:Int)=View.MeasureSpec.makeMeasureSpec(n,View.MeasureSpec.EXACTLY)
        v.measure(exact(360),exact(height));v.layout(0,0,360,height)
    }
    private fun apply(root:LeafView,name:String){root.stageNative(bytes(name));root.applyNative()}
    private fun all(v:View):List<View> = listOf(v)+if(v is android.view.ViewGroup)
        (0 until v.childCount).flatMap {all(v.getChildAt(it))} else emptyList()
    private fun bounds(root:LeafView,v:View)=Rect(0,0,v.width,v.height).also {root.offsetDescendantRectToMyCoords(v,it)}
    private fun exercise(modern:Boolean) {
        versionSuffix=if(modern)"" else "-9"
        val controller=Robolectric.buildActivity(Activity::class.java).setup()
        val activity=controller.get()
        val rt=LeafRuntime::class.java.getDeclaredConstructor(Long::class.javaPrimitiveType)
            .apply {isAccessible=true}.newInstance(1L)
        val root=LeafView(activity,rt)
        val content=LeafWindowContent(activity,root){}
        activity.setContentView(content)
        fun present(keyboard:Boolean){
            if(modern) {
                Modern.dispatch(content,keyboard)
                layout(content,624)
            }else{
                // Legacy adjustResize owns both bars and IME: these sizes are
                // delivered by the decor, already fitted to the usable window.
                @Suppress("DEPRECATION")
                content.dispatchApplyWindowInsets(androidx.core.view.WindowInsetsCompat.Builder()
                    .setSystemWindowInsets(androidx.core.graphics.Insets.of(0,16,0,if(keyboard)288 else 8))
                    .build().toWindowInsets()!!)
                layout(content,if(keyboard)320 else 600)
                assertEquals(0,content.paddingBottom)
            }
            assertEquals(if(keyboard)320 else 600,root.height)
        }
        present(false)
        root.bindNative(bytes("init"));root.activityMount=1;apply(root,"init");root.editorsActiveNative(true)
        assertTrue(content.canRouteBack(root))
        val body=all(root).filterIsInstance<EditText>().single {it.tag.toString().endsWith(":body")}
        val status=all(root).filterIsInstance<TextView>().single {it.tag.toString().endsWith(":saveStatus")}
        body.requestFocus();body.selectAll()
        val ic=body.onCreateInputConnection(EditorInfo())!!
        ic.commitText("草稿😀\n第二行",1)
        val editable=body.text
        apply(root,"edit");body.setSelection(2,4)
        assertTrue(ic.setComposingRegion(0,2))
        present(true);apply(root,"shown");present(true)
        if(modern)assertFalse("let the system IME consume Back first",content.canRouteBack(root))
        assertSame(editable,body.text);assertTrue(body.hasFocus())
        assertEquals(2,body.selectionStart);assertEquals(4,body.selectionEnd)
        val footer=bounds(root,status);val editor=bounds(root,body)
        assertTrue("editor=$editor status=$footer available=${root.height}",
            editor.height()>0 && editor.bottom<=footer.top && footer.bottom<=root.height)
        assertEquals(0,BaseInputConnection.getComposingSpanStart(body.text))
        assertEquals(2,BaseInputConnection.getComposingSpanEnd(body.text))
        assertTrue(ic.finishComposingText())
        present(false);apply(root,"hidden");present(false)
        assertTrue(content.canRouteBack(root))
        val request=requireNotNull(root.beginBack())
        assertTrue(root.confirmBack(request))
        assertEquals(listOf(0,2),InputSink.backPhases.takeLast(2))
        assertTrue(bounds(root,body).height()>editor.height())
        assertTrue(body.hasFocus());assertSame(editable,body.text)
        // Rotate: no View or Editable survives. Only the key and UTF-16 selection
        // go to the new Activity, and only an accepted native model supplies text.
        rt.retainEditorFocus(root)
        rt.pauseWindow(1,rotating=true)
        assertEquals(listOf(3,2),InputSink.phases.takeLast(2))
        val rotated=LeafView(activity,rt)
        rotated.bindNative(bytes("rotated"));apply(rotated,"rotated")
        rt.restoreEditorFocus(rotated)
        val restored=all(rotated).filterIsInstance<EditText>().single {it.tag.toString().endsWith(":body")}
        assertNotSame(body,restored);assertTrue(restored.hasFocus())
        assertEquals("草稿😀\n第二行末笔",restored.text.toString())
        assertEquals(2,restored.selectionStart);assertEquals(4,restored.selectionEnd)
        val n=InputSink.phases.size;rt.pauseWindow(2,rotating=false)
        assertEquals(listOf(2),InputSink.phases.drop(n))
        rotated.disposeNative()
        root.disposeNative();assertEquals(0,root.childCount)
        controller.pause().stop().destroy()
    }
    private object Modern {
        fun dispatch(content:LeafWindowContent,shown:Boolean) {
            val insets=WindowInsets.Builder()
                .setInsets(WindowInsets.Type.statusBars(),Insets.of(0,16,0,0))
                .setInsets(WindowInsets.Type.navigationBars(),Insets.of(0,0,0,8))
                .setInsets(WindowInsets.Type.ime(),Insets.of(0,0,0,if(shown)288 else 0))
                .setVisible(WindowInsets.Type.ime(),shown).build()
            content.dispatchApplyWindowInsets(insets)
            assertEquals(shown,content.imeVisible)
        }
    }
    @Test fun unionOfImeAndSystemBarsOnEdgeToEdgeWindow()=exercise(true)
    @Test @Config(sdk=[28,29]) fun legacyDecorIsAlreadyResized()=exercise(false)
}
