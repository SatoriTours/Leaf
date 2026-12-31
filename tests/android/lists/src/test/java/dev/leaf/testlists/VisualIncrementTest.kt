package dev.leaf.testlists

import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.TextView
import dev.leaf.runtime.LeafRuntime
import dev.leaf.runtime.LeafView
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],shadows=[InputSink::class],instrumentedPackages=["dev.leaf.runtime"])
class VisualIncrementTest {
    private fun host():LeafView {
        val runtime=LeafRuntime::class.java.getDeclaredConstructor(Long::class.javaPrimitiveType)
            .apply {isAccessible=true}.newInstance(1L)
        return LeafView(RuntimeEnvironment.getApplication(),runtime)
    }
    private fun bytes(name:String)=File(System.getProperty("leaf.layout.frames"),"$name.lav").readBytes()
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap {getChildAt(it).all()} else emptyList()
    private fun revision(frame:ByteArray):Long =
        ByteBuffer.wrap(frame).order(ByteOrder.LITTLE_ENDIAN).getLong(20)
    private fun setLong(frame:ByteArray,offset:Int,value:Long)=
        ByteBuffer.wrap(frame).order(ByteOrder.LITTLE_ENDIAN).putLong(offset,value)
    private fun setInt(frame:ByteArray,offset:Int,value:Int)=
        ByteBuffer.wrap(frame).order(ByteOrder.LITTLE_ENDIAN).putInt(offset,value)
    private fun spinnerAngle(view:View):Int {
        val field=checkNotNull(view.background).javaClass.getDeclaredField("angle")
        field.isAccessible=true
        return field.getInt(view.background)
    }

    @Test fun visualIncrementAppliesWithoutRelayoutAndRejectsMalformedFrames(){
        val view=host()
        val initial=bytes("visual-initial")
        val first=bytes("visual-first")
        val second=bytes("visual-second")
        view.bindNative(initial);view.activityMount=1L
        view.stageNative(initial);view.applyNative()
        val all=view.all()
        val spinner=all.filterIsInstance<TextView>().single{it.contentDescription=="loading"}
        val skeleton=all.filterIsInstance<TextView>().single{it !is Button && it.contentDescription!="loading"}
        val go=all.filterIsInstance<Button>().single{it.text=="go"}
        assertEquals(0,spinnerAngle(spinner))
        assertEquals(1.0f,skeleton.alpha,0.0001f)

        view.stageNative(first);view.applyNative()
        assertEquals(36,spinnerAngle(spinner))
        assertTrue(skeleton.alpha in 0.98f..1.0f && skeleton.alpha<1.0f)
        assertEquals("loading",spinner.contentDescription)
        InputSink.eventRevisions.clear();go.performClick()
        assertEquals(listOf(revision(first)),InputSink.eventRevisions)

        view.stageNative(second);view.applyNative()
        assertEquals(180,spinnerAngle(spinner))
        assertTrue(skeleton.alpha in 0.74f..0.76f)
        InputSink.eventRevisions.clear();go.performClick()
        assertEquals(listOf(revision(second)),InputSink.eventRevisions)

        val angle=spinnerAngle(spinner);val alpha=skeleton.alpha
        fun rejected(frame:ByteArray){
            assertThrows(RuntimeException::class.java){view.stageNative(frame)}
            assertEquals(angle,spinnerAngle(spinner))
            assertEquals(alpha,skeleton.alpha,0.0001f)
        }
        var bad=first.clone();bad[0]=(bad[0].toInt()+1).toByte();rejected(bad)
        bad=first.clone();setLong(bad,32,0x7fffffffffffffffL);rejected(bad)
        bad=first.clone();setInt(bad,40,9999);rejected(bad)
        bad=first.clone();setLong(bad,12,999L);rejected(bad)
        bad=first.clone();setLong(bad,4,999L);rejected(bad)
        bad=first.clone();setLong(bad,20,1L);rejected(bad)
        bad=first.clone();setInt(bad,28,1);rejected(bad)
        bad=first.clone();bad+=byteArrayOf(0,0,0,0);rejected(bad)
        assertThrows(RuntimeException::class.java){view.geometryNative(first)}
        assertThrows(RuntimeException::class.java){view.replayNative(first)}

        val staged=second.clone();setLong(staged,20,revision(second)+1)
        view.stageNative(staged);view.discardNative()
        assertEquals(angle,spinnerAngle(spinner))
        assertEquals(alpha,skeleton.alpha,0.0001f)

        view.replayNative(initial)
        val restoredSpinner=view.all().filterIsInstance<TextView>().single{it.contentDescription=="loading"}
        val restoredSkeleton=view.all().filterIsInstance<TextView>().single{it !is Button && it.contentDescription!="loading"}
        assertEquals(0,spinnerAngle(restoredSpinner))
        assertEquals(1.0f,restoredSkeleton.alpha,0.0001f)
        InputSink.eventRevisions.clear()
        view.all().filterIsInstance<Button>().single{it.text=="go"}.performClick()
        assertEquals(listOf(revision(initial)),InputSink.eventRevisions)

        view.stageNative(first);view.applyNative()
        assertEquals(36,spinnerAngle(restoredSpinner))
        view.disposeNative()
    }
}
