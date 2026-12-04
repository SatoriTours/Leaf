package dev.leaf.runtime

import android.app.Activity
import android.app.Dialog
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ScrollView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat

/** A separate focus/touch window. The scrim fills this window, not the Activity;
 * only an accepted candidate shows or dismisses it. */
internal class LeafDialogWindow(
    activity:Activity, val surface:LeafView, val root:Long, val dockRight:Boolean,
    private val capture:()->DialogTarget?,
    private val request:(DialogTarget,Int)->Unit
):Dialog(activity) {
    private var sheetWidth=1
    private var sheetColor:Int?=null
    private val viewport=object:ScrollView(context) {
        override fun onMeasure(widthMeasureSpec:Int,heightMeasureSpec:Int) {
            val width=if(!dockRight)widthMeasureSpec else {
                val available=if(MeasureSpec.getMode(widthMeasureSpec)==MeasureSpec.UNSPECIFIED)
                    sheetWidth else MeasureSpec.getSize(widthMeasureSpec)
                MeasureSpec.makeMeasureSpec(minOf(available,sheetWidth),MeasureSpec.EXACTLY)
            }
            super.onMeasure(width,heightMeasureSpec)
        }
    }.apply {
        isFillViewport=dockRight
        isClickable=true
        isFocusable=false
        descendantFocusability=ViewGroup.FOCUS_AFTER_DESCENDANTS
        addView(surface,FrameLayout.LayoutParams(-1,-2))
    }
    private val scrim=FrameLayout(context).apply {
        importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_NO
        setOnClickListener { capture()?.let { request(it,2) } }
        addView(viewport,if(dockRight)FrameLayout.LayoutParams(-2,-1,Gravity.RIGHT or Gravity.TOP)
            else FrameLayout.LayoutParams(-2,-2,Gravity.CENTER))
    }
    private var active=false
    private var imeVisible=false
    private var unregister:(()->Unit)?=null
    internal var backRoute:BackRoute?=null
        private set
    internal inner class BackRoute {
        private var start:DialogTarget?=null
        fun begin() {if(backRoute===this && start==null)start=target()}
        fun cancel() {start=null}
        fun commit(implicit:Boolean) {
            if(backRoute!==this)return
            val captured=if(implicit)target() else start
            start=null
            invoke(captured,4)
        }
    }
    private var keyTarget:Pair<Int,DialogTarget>?=null
    private fun hasIme():Boolean = imeVisible ||
        ViewCompat.getRootWindowInsets(scrim)?.isVisible(WindowInsetsCompat.Type.ime())==true

    init {
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        setCancelable(false)
        setContentView(scrim)
        checkNotNull(window).apply {
            setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            setDimAmount(0.48f)
            setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
            setGravity(Gravity.CENTER)
            // API 26–29 keeps fitting decor/adjustResize. A modern Sheet
            // owns insets once, independently of the Activity behind it.
            if(dockRight && Build.VERSION.SDK_INT>=30)WindowCompat.setDecorFitsSystemWindows(this,false)
        }
        ViewCompat.setOnApplyWindowInsetsListener(scrim) { _, insets ->
            if(dockRight && Build.VERSION.SDK_INT>=30){
                val edges=insets.getInsets(WindowInsetsCompat.Type.systemBars() or
                    WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime())
                scrim.setPadding(edges.left,edges.top,edges.right,edges.bottom)
            }
            val shown=insets.isVisible(WindowInsetsCompat.Type.ime())
            if(shown!=imeVisible){imeVisible=shown;refreshBack()}
            insets
        }
    }

    fun resize(width:Int,height:Int,color:Int) {
        if(dockRight) {
            if(sheetWidth!=width){sheetWidth=width;viewport.requestLayout()}
            if(sheetColor!=color){sheetColor=color;viewport.setBackgroundColor(color)}
        } else {
            val frame=viewport.layoutParams as FrameLayout.LayoutParams
            if(frame.width!=width){frame.width=width;viewport.layoutParams=frame}
        }
        val body=surface.layoutParams
        if(body.height!=height){body.height=height;surface.layoutParams=body}
    }

    fun publish() {
        if(!isShowing){
            show()
            window!!.setLayout(ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.MATCH_PARENT)
            ViewCompat.requestApplyInsets(scrim)
        }
        refreshBack()
    }

    fun setActive(value:Boolean) {
        active=value
        refreshBack()
    }

    fun resetBack() {
        keyTarget=null
        backRoute=null
        val dispose=unregister
        unregister=null
        dispose?.invoke()
    }

    private fun refreshBack() {
        if(!active || !isShowing || hasIme()){resetBack();return}
        if(Build.VERSION.SDK_INT>=33 && backRoute==null){
            val route=BackRoute()
            unregister=Api33.register(this,route)
            backRoute=route
        }
    }

    private fun target():DialogTarget? = if(active && isShowing && !hasIme())capture() else null
    private fun invoke(captured:DialogTarget?, source:Int) {
        if(captured!=null && captured==target())request(captured,source)
    }

    @Deprecated("Legacy system Back for API26–32")
    override fun onBackPressed() {
        if(hasIme())WindowCompat.getInsetsController(window!!,scrim).hide(WindowInsetsCompat.Type.ime())
        else invoke(target(),4)
    }

    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        if(event.keyCode!=KeyEvent.KEYCODE_ESCAPE && event.keyCode!=KeyEvent.KEYCODE_BACK)
            return super.dispatchKeyEvent(event)
        if(hasIme()){
            keyTarget=null
            return super.dispatchKeyEvent(event)
        }
        if(event.action==KeyEvent.ACTION_DOWN && event.repeatCount==0)
            keyTarget=target()?.let {event.keyCode to it}
        if(event.action==KeyEvent.ACTION_UP){
            val captured=keyTarget
            keyTarget=null
            if(!event.isCanceled && captured?.first==event.keyCode)
                invoke(captured.second,if(event.keyCode==KeyEvent.KEYCODE_ESCAPE)0 else 4)
        }
        return true
    }

    override fun dismiss() {
        resetBack()
        super.dismiss()
    }

    @android.annotation.TargetApi(33)
    private object Api33 {
        fun register(host:LeafDialogWindow,route:BackRoute):()->Unit {
            val dispatcher=host.onBackInvokedDispatcher
            val callback=if(Build.VERSION.SDK_INT>=34)Api34.callback(route)
                else android.window.OnBackInvokedCallback {route.commit(implicit=true)}
            dispatcher.registerOnBackInvokedCallback(0,callback)
            return { dispatcher.unregisterOnBackInvokedCallback(callback) }
        }
    }
    @android.annotation.TargetApi(34)
    private object Api34 {
        fun callback(route:BackRoute)=object:android.window.OnBackAnimationCallback {
            override fun onBackStarted(event:android.window.BackEvent) {route.begin()}
            override fun onBackCancelled() {route.cancel()}
            override fun onBackInvoked() {route.commit(implicit=false)}
        }
    }
}

/** An opaque accepted target scoped to this Dialog window (capture/request
 * are tied to that exact window), its mount and its revision. */
internal data class DialogTarget(val session:Long,val mount:Long,val revision:Long,val root:Long)
