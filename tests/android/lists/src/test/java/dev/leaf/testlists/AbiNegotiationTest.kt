package dev.leaf.testlists

import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.TextView
import dev.leaf.runtime.AndroidViewsBridge
import dev.leaf.runtime.LeafRuntime
import dev.leaf.runtime.LeafView
import java.io.File
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],shadows=[InputSink::class],instrumentedPackages=["dev.leaf.runtime"])
class AbiNegotiationTest {
    private fun host():LeafView {
        val runtime=LeafRuntime::class.java.getDeclaredConstructor(Long::class.javaPrimitiveType)
            .apply {isAccessible=true}.newInstance(1L)
        return LeafView(RuntimeEnvironment.getApplication(),runtime)
    }
    private fun bytes(name:String)=File(System.getProperty("leaf.layout.frames"),"$name.lav").readBytes()
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap {getChildAt(it).all()} else emptyList()
    private fun spinnerAngle(view:View):Int {
        val field=checkNotNull(view.background).javaClass.getDeclaredField("angle")
        field.isAccessible=true
        return field.getInt(view.background)
    }
    private fun mount(name:String):Pair<LeafView,View> {
        val view=host()
        val initial=bytes("$name-initial")
        view.bindNative(initial);view.activityMount=1L
        view.stageNative(initial);view.applyNative()
        val spinner=view.all().filterIsInstance<TextView>().single{it.contentDescription=="loading"}
        return Pair(view,spinner)
    }

    @Test fun sdkBranchSelectorsSeparateOldActionAndNewVisualFields(){
        for(sdk in listOf(26,27)){
            assertEquals(15,AndroidViewsBridge.maxActionAbiForSdk(sdk))
            assertEquals(17,AndroidViewsBridge.maxVisualAbiForSdk(sdk))
            assertEquals(7,AndroidViewsBridge.maxViewsAbiForSdk(sdk))
            assertEquals(11,AndroidViewsBridge.maxP2AbiForSdk(sdk))
            assertEquals(9,AndroidViewsBridge.maxGalleryAbiForSdk(sdk))
            // Old JNI sees only MAX_ACTION_ABI=15 on API26/27, never the legacy cap-16 defect.
            assertEquals(15,minOf(AndroidViewsBridge.maxActionAbiForSdk(sdk),16))
        }
        for(sdk in listOf(28,34)){
            assertEquals(16,AndroidViewsBridge.maxActionAbiForSdk(sdk))
            assertEquals(18,AndroidViewsBridge.maxVisualAbiForSdk(sdk))
            assertEquals(8,AndroidViewsBridge.maxViewsAbiForSdk(sdk))
            assertEquals(12,AndroidViewsBridge.maxP2AbiForSdk(sdk))
            assertEquals(10,AndroidViewsBridge.maxGalleryAbiForSdk(sdk))
            assertEquals(16,minOf(AndroidViewsBridge.maxActionAbiForSdk(sdk),16))
        }
        assertEquals(16,AndroidViewsBridge.MAX_ACTION_ABI)
        assertEquals(18,AndroidViewsBridge.MAX_VISUAL_ABI)
        assertEquals(8,AndroidViewsBridge.MAX_VIEWS_ABI)
    }

    @Test fun api34AcceptsLavgAndLavjAfterSeparateNegotiation(){
        val (view,spinner)=mount("visual-abi18")
        assertEquals(0,spinnerAngle(spinner))
        view.stageNative(bytes("visual-abi18-first"));view.applyNative()
        assertEquals(36,spinnerAngle(spinner))
        view.disposeNative()
    }

    @Test @Config(sdk=[28])
    fun api28AlsoSeparatesOldActionAndNewVisualNegotiation(){
        assertEquals(16,AndroidViewsBridge.MAX_ACTION_ABI)
        assertEquals(18,AndroidViewsBridge.MAX_VISUAL_ABI)
        assertEquals(8,AndroidViewsBridge.MAX_VIEWS_ABI)
        val (view,spinner)=mount("visual-abi18")
        assertEquals(0,spinnerAngle(spinner))
        view.stageNative(bytes("visual-abi18-first"));view.applyNative()
        assertEquals(36,spinnerAngle(spinner))
        view.disposeNative()
    }
}
