package dev.leaf.runtime

import android.app.Activity
import android.os.Bundle
import android.os.Build
import android.util.Log
import android.view.Choreographer
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.View
import android.widget.FrameLayout
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat

/** Exactly one owner of the usable viewport:
 * 26–29: the normal fitting decor + adjustResize lays out this content.
 * 30+: use edge-to-edge coordinates and inset the content once per edge
 * by the union (maximum), not the sum of the IME, system bars and cutout. */
internal class LeafWindowContent(activity:Activity,child:View,onImeChanged:()->Unit):FrameLayout(activity) {
    private var typedImeVisible=false
    val imeVisible:Boolean get()=if(Build.VERSION.SDK_INT>=30)typedImeVisible else
        ViewCompat.getRootWindowInsets(this)?.isVisible(WindowInsetsCompat.Type.ime())==true
    fun canRouteBack(view:LeafView)=!imeVisible && view.canNavigateBack()
    init {
        if(Build.VERSION.SDK_INT>=30){
            activity.window.setDecorFitsSystemWindows(false)
            setOnApplyWindowInsetsListener { _,insets ->
                val edges=insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout() or WindowInsets.Type.ime())
                setPadding(edges.left,edges.top,edges.right,edges.bottom)
                val shown=insets.isVisible(WindowInsets.Type.ime())
                if(shown!=typedImeVisible){typedImeVisible=shown;onImeChanged()}
                insets
            }
        }
        addView(child,LayoutParams(-1,-1))
    }
}

/** Generic single-window host. The retained non-configuration holder owns only
 * a numeric Runtime ID. Every Activity gets fresh native Views and mount token.
 * A demand-driven main-Looper Choreographer callback drains existing
 * TaskService safe turns and animations only while resumed and the native
 * owner has pending work; accepted view facts, lifecycle and viewport changes
 * wake it. Pause removes it, with no worker UI access, busy polling or
 * catch-up loop. */
abstract class LeafActivity : Activity() {
    protected abstract val leafLibrary: String
    protected lateinit var leafRuntime: LeafRuntime
        private set
    protected lateinit var leafView: LeafView
        private set
    private lateinit var leafContent:LeafWindowContent
    private var resumed = false
    private var framePending = false
    private var stoppedByFailure = false
    private var inFrame = false
    private var wakeDuringFrame = false
    private var layoutPosted = false
    private var contentWidth = 0
    private var contentHeight = 0
    private interface BackRegistration { fun dispose() }
    private data class BackTarget(val tooltip:Long=0L,val request:LeafView.BackRequest?=null,
                                  val popover:LeafView.PopoverTarget?=null)
    private var backRegistration:BackRegistration?=null
    private var nextRegistration=0L
    private var activeRegistration=0L
    private var registrationMount=0L
    private var animationRegistration=false
    private var gestureRegistration=0L
    private var gestureTarget:BackTarget?=null
    private var backPending=false
    private fun backEligible(gen:Long):Boolean =
        gen!=0L && gen==activeRegistration && resumed && !stoppedByFailure &&
        ::leafView.isInitialized && leafView.activityMount!=0L &&
        leafView.activityMount==registrationMount && !isFinishing && !isDestroyed &&
        !leafContent.imeVisible && !leafView.hasDialog()
    private fun invalidateBackRegistration() {
        gestureTarget?.request?.let {if(::leafView.isInitialized)leafView.cancelBack(it)}
        gestureTarget=null;gestureRegistration=0
        activeRegistration=0;registrationMount=0
        backRegistration?.dispose();backRegistration=null
    }
    private fun captureTarget():BackTarget? {
        if(!resumed || stoppedByFailure || !::leafView.isInitialized ||
            leafView.activityMount==0L || leafContent.imeVisible || leafView.hasDialog())return null
        if(leafView.hasPopover())return leafView.popoverBackTarget()?.let {BackTarget(popover=it)}
        val token=leafView.tooltipIdentity()
        if(token!=0L)return BackTarget(tooltip=token,request=null)
        if(leafView.canNavigateBack()){
            val request=leafView.beginBack() ?: return null
            return BackTarget(tooltip=0,request=request)
        }
        return null
    }
    private fun beginBackGesture(gen:Long) {
        if(!backEligible(gen) || backPending || gestureTarget!=null)return
        val target=captureTarget() ?: return
        gestureRegistration=gen
        gestureTarget=target
    }
    private fun cancelBackGesture(gen:Long) {
        if(gen==0L || gen!=gestureRegistration)return
        val target=gestureTarget
        gestureTarget=null;gestureRegistration=0
        if(target!=null && target.request!=null)leafView.cancelBack(target.request)
    }
    private fun invokeBackGesture(gen:Long,allowImplicit:Boolean) {
        if(!backEligible(gen) || backPending)return
        var target=gestureTarget
        if(target!=null && gestureRegistration==gen){
            gestureTarget=null;gestureRegistration=0
        } else {
            if(!allowImplicit)return
            target=captureTarget() ?: return
        }
        commitTarget(target)
    }
    private fun invokeLegacyBack() {
        if(backPending || !resumed || stoppedByFailure)return
        val target=captureTarget() ?: return
        commitTarget(target)
    }
    private fun commitTarget(target:BackTarget) {
        if(target.popover!=null)leafView.dismissPopoverFromBack(target.popover)
        else if(target.tooltip!=0L)leafView.dismissTooltip(target.tooltip)
        else if(target.request!=null)backPending=leafView.confirmBack(target.request)
    }
    private fun refreshSystemBack() {
        val tooltipEligible=::leafView.isInitialized && !leafContent.imeVisible && leafView.hasTooltip()
        val eligible=resumed && !stoppedByFailure && leafView.activityMount!=0L && !leafView.hasDialog() &&
            (leafContent.canRouteBack(leafView) || tooltipEligible ||
                (!leafContent.imeVisible && leafView.hasPopover()))
        if(!eligible) {invalidateBackRegistration();return}
        if(backRegistration!=null && registrationMount==leafView.activityMount)return
        invalidateBackRegistration()
        if(Build.VERSION.SDK_INT<33)return
        incRegistration()
        val gen=nextRegistration
        activeRegistration=gen;registrationMount=leafView.activityMount
        animationRegistration=Build.VERSION.SDK_INT>=34
        backRegistration=if(animationRegistration)Back34.register(this,gen) else Back33.register(this,gen)
    }
    private fun incRegistration() {
        nextRegistration=if(nextRegistration==Long.MAX_VALUE)1L else nextRegistration+1
    }
    private object Back33 {
        fun register(host:LeafActivity,gen:Long):BackRegistration {
            val callback=android.window.OnBackInvokedCallback {host.invokeBackGesture(gen,true)}
            host.onBackInvokedDispatcher.registerOnBackInvokedCallback(0,callback)
            return object:BackRegistration {
                override fun dispose() {host.onBackInvokedDispatcher.unregisterOnBackInvokedCallback(callback)}
            }
        }
    }
    private object Back34 {
        fun register(host:LeafActivity,gen:Long):BackRegistration {
            val callback=object:android.window.OnBackAnimationCallback {
                override fun onBackStarted(event:android.window.BackEvent) {host.beginBackGesture(gen)}
                override fun onBackProgressed(event:android.window.BackEvent) {} // No second history/animation commit.
                override fun onBackCancelled() {host.cancelBackGesture(gen)}
                override fun onBackInvoked() {host.invokeBackGesture(gen,false)}
            }
            host.onBackInvokedDispatcher.registerOnBackInvokedCallback(0,callback)
            return object:BackRegistration {
                override fun dispose() {host.onBackInvokedDispatcher.unregisterOnBackInvokedCallback(callback)}
            }
        }
    }
    @Deprecated("Legacy system back for API26–32")
    override fun onBackPressed() {
        if(::leafView.isInitialized && leafView.hasDialog())return // the Dialog window owns Back
        if(Build.VERSION.SDK_INT<33 && resumed && leafContent.imeVisible) {
            // The IME keeps priority: never route a Back to a tooltip or page
            // while the system keyboard is visible.
            WindowCompat.getInsetsController(window,leafView).hide(WindowInsetsCompat.Type.ime())
        } else if(::leafView.isInitialized && !leafContent.imeVisible && leafView.dismissTooltip())return
        else if(Build.VERSION.SDK_INT<33 && resumed && (leafView.hasPopover() || leafView.canNavigateBack()))invokeLegacyBack()
        else super.onBackPressed()
    }
    private val frames get() = Choreographer.getInstance()
    // One Choreographer callback per needed ordinary turn. While tasks or
    // animations are pending it follows the system display cadence; when idle
    // it stops completely until a view fact, lifecycle or viewport wakes it.
    private val frame = object : Choreographer.FrameCallback {
        override fun doFrame(time: Long) {
            framePending = false
            if (!resumed || stoppedByFailure || !::leafView.isInitialized ||
                leafView.activityMount == 0L) return
            val mount = leafView.activityMount
            var next = false
            inFrame = true
            wakeDuringFrame = false
            try {
                val ran = leafRuntime.turn(mount)
                if (!stoppedByFailure && ::leafView.isInitialized && leafView.activityMount == mount) {
                    backPending=false
                    refreshSystemBack()
                    if (resumed && !stoppedByFailure && leafView.activityMount == mount) {
                        val pending = ran && leafRuntime.pending(mount)
                        next = pending || wakeDuringFrame
                    } else next = wakeDuringFrame
                }
            } catch (error: Throwable) {
                stoppedByFailure = true
                onLeafFailure(error)
                next = false
            } finally {
                inFrame = false
                wakeDuringFrame = false
            }
            if (next) requestFrame()
        }
    }
    protected open fun createLeafView(): LeafView = LeafView(this, leafRuntime)
    protected open fun onLeafAttached(view: LeafView) {}
    protected open fun onLeafFailure(error: Throwable) { Log.e("LeafRuntime", "Native host stopped", error) }
    internal fun wake() {
        if (inFrame) wakeDuringFrame = true else requestFrame()
    }
    private fun requestFrame() {
        if (resumed && !stoppedByFailure && ::leafView.isInitialized &&
            leafView.activityMount != 0L && !framePending) {
            framePending = true; frames.postFrameCallback(frame)
        }
    }
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        AndroidViewsBridge.loadRuntime(leafLibrary)
        leafRuntime = lastNonConfigurationInstance as? LeafRuntime ?: LeafRuntime.create(applicationContext)
        leafRuntime.setWakeTarget(this)
        leafView = createLeafView()
        leafContent=LeafWindowContent(this,leafView){leafView.cancelPopoverKeys();refreshSystemBack()}
        leafView.tooltipVisibilityListener={ if(::leafContent.isInitialized)refreshSystemBack() }
        leafView.dialogVisibilityListener={ if(::leafContent.isInitialized)refreshSystemBack() }
        leafView.popoverVisibilityListener={
            invalidateBackRegistration()
            if(::leafContent.isInitialized)refreshSystemBack()
        }
        leafView.imeVisibleForPopover={leafContent.imeVisible}
        setContentView(leafContent)
        if (Build.VERSION.SDK_INT >= 30) window.insetsController?.setSystemBarsAppearance(
            WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS,
            WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS)
        else @Suppress("DEPRECATION") run {
            window.decorView.systemUiVisibility = window.decorView.systemUiVisibility or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
        }
        leafView.addOnLayoutChangeListener { _, l,t,r,b, oldL,oldT,oldR,oldB ->
            // Never mount/measure/mutate the view tree from an Android layout
            // callback. One posted message observes the latest dimensions.
            if(r-l!=oldR-oldL || b-t!=oldB-oldT)postViewport()
        }
    }
    private fun postViewport(){
        if(layoutPosted || stoppedByFailure)return
        layoutPosted=true
        leafView.post {
            layoutPosted=false
            if(!stoppedByFailure && !isDestroyed && !isFinishing)attachForCurrentSize()
        }
    }
    private fun attachForCurrentSize() {
        if(stoppedByFailure)return
        val width = leafView.width; val height = leafView.height
        if (width <= 0 || height <= 0 || (width == contentWidth && height == contentHeight)) return
        try {
            val old = leafView.activityMount
            val scale = resources.displayMetrics.density.toDouble()
            if(old!=0L){
                // In particular, do not detach a composing EditText just because
                // the keyboard changed the window height. Resume retries a
                // size that arrived while paused.
                if(!resumed)return
                if(!leafRuntime.resize(old,width/scale,height/scale))return
                contentWidth=width;contentHeight=height
                requestFrame()
                return
            }
            val mount = leafRuntime.attach(leafView, width/scale, height/scale, scale)
            contentWidth = width; contentHeight = height
            if (resumed) leafRuntime.resume(mount)
            leafRuntime.restoreEditorFocus(leafView)
            onLeafAttached(leafView)
            refreshSystemBack()
            requestFrame()
        } catch (error: Throwable) { stoppedByFailure = true; onLeafFailure(error) }
    }

    override fun onResume() {
        super.onResume(); resumed = true
        if (::leafView.isInitialized && leafView.activityMount != 0L) leafRuntime.resume(leafView.activityMount)
        if (::leafView.isInitialized) { postViewport();refreshSystemBack();requestFrame() }
    }
    override fun dispatchKeyEvent(event:android.view.KeyEvent):Boolean {
        if(::leafView.isInitialized && !leafView.hasDialog() && !leafView.hasPopover() &&
            (event.keyCode==android.view.KeyEvent.KEYCODE_ESCAPE ||
             event.keyCode==android.view.KeyEvent.KEYCODE_BACK) &&
            event.action==android.view.KeyEvent.ACTION_UP && !leafContent.imeVisible &&
            leafView.dismissTooltip())return true
        return super.dispatchKeyEvent(event)
    }
    override fun onPause() {
        if (::leafView.isInitialized)leafView.dismissActionMenu()
        if (::leafView.isInitialized)leafView.pauseToastTimers()
        if (::leafView.isInitialized)leafView.pauseTooltip()
        if (::leafView.isInitialized)invalidateBackRegistration()
        resumed = false
        backRegistration?.dispose();backRegistration=null
        backPending=false
        frames.removeFrameCallback(frame); framePending = false; wakeDuringFrame = false
        if (::leafView.isInitialized && leafView.activityMount != 0L)try {
            leafRuntime.pauseWindow(leafView.activityMount,isChangingConfigurations && !stoppedByFailure)
        }catch(error:Throwable){onLeafFailure(error)}
        super.onPause()
    }
    @Deprecated("The retained holder contains no Activity or View")
    override fun onRetainNonConfigurationInstance(): Any? {
        if(!::leafRuntime.isInitialized)return null
        if(::leafView.isInitialized)leafRuntime.retainEditorFocus(leafView)
        return leafRuntime
    }
    override fun onDestroy() {
        frames.removeFrameCallback(frame); framePending = false; wakeDuringFrame = false
        invalidateBackRegistration()
        if(::leafView.isInitialized){leafView.pauseTooltip();leafView.dismissActionMenu();leafView.pauseToastTimers()}
        try {
            val mount = if (::leafView.isInitialized) leafView.activityMount else 0L
            if (mount != 0L && leafRuntime.detach(mount)) leafView.activityMount = 0
        } catch (error: Throwable) { onLeafFailure(error) }
        finally {if(::leafView.isInitialized)leafView.closeDialogWindow()}
        if (::leafRuntime.isInitialized) {
            leafRuntime.clearWakeTarget(this)
            if (!isChangingConfigurations) {
                try { leafRuntime.close() } catch (error: Throwable) { onLeafFailure(error) }
            }
        }
        super.onDestroy()
    }
}
