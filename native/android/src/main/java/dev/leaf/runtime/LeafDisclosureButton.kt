package dev.leaf.runtime

import android.content.Context
import android.graphics.Path
import android.graphics.Rect
import android.os.Bundle
import android.view.Gravity
import android.view.KeyEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import android.widget.CompoundButton
import androidx.core.view.ViewCompat
import kotlin.math.roundToInt

/** The shared node is a checked control for transport, but the native affordance
 * is an expand/collapse button. Only accepted editor effects change its state. */
internal class LeafDisclosureButton(context:Context,private val revision:()->Long,
    private val fact:(LeafDisclosureButton,Long,Boolean)->Boolean)
    :CompoundButton(context,null,android.R.attr.buttonStyle),LeafCheckedControl {
    override val checkedBinding=CheckedBinding(this){_,_->true}
    private data class KeyRequest(val code:Int,val time:Long,val revision:Long,val value:Boolean)
    private var held:KeyRequest?=null
    private var ready=false
    private var clickAccepted=false

    init {
        buttonDrawable=null
        isAllCaps=false
        isFocusable=true
        gravity=Gravity.START or Gravity.CENTER_VERTICAL
        minHeight=0;minimumHeight=0
        val inset=(8*resources.displayMetrics.density).roundToInt()
        setPaddingRelative(inset,0,inset,0)
        ready=true
        refreshIndicator()
    }

    internal fun refreshIndicator(){
        val arrow=Path().apply {
            if(isChecked){moveTo(5f,8f);lineTo(12f,15f);lineTo(19f,8f)}
            else{moveTo(8f,5f);lineTo(15f,12f);lineTo(8f,19f)}
        }
        val edge=(16*resources.displayMetrics.density).roundToInt().coerceAtLeast(1)
        setCompoundDrawablesRelativeWithIntrinsicBounds(null,null,
            GalleryGlyph(listOf(arrow to false),currentTextColor,edge),null)
        ViewCompat.setStateDescription(this,if(isChecked)"已展开" else "已折叠")
    }

    override fun setChecked(value:Boolean){
        val changed=isChecked!=value
        super.setChecked(value)
        if(ready && changed)refreshIndicator()
    }

    private fun request(value:Boolean):Boolean =
        isEnabled && value!=isChecked && checkedBinding.generation>0 &&
            fact(this,checkedBinding.generation,value)

    override fun toggle() {clickAccepted=request(!isChecked)}

    override fun performClick():Boolean {
        clickAccepted=false
        // CompoundButton calls the override above, then the normal View click
        // plumbing. There is no ordinary business click listener to consume it.
        val stock=super.performClick()
        return stock || clickAccepted
    }

    override fun getAccessibilityClassName():CharSequence=Button::class.java.name

    override fun onInitializeAccessibilityNodeInfo(info:AccessibilityNodeInfo){
        super.onInitializeAccessibilityNodeInfo(info)
        info.isCheckable=false
        info.isChecked=false
        if(isEnabled)info.addAction(if(isChecked)AccessibilityNodeInfo.AccessibilityAction.ACTION_COLLAPSE
            else AccessibilityNodeInfo.AccessibilityAction.ACTION_EXPAND)
    }

    override fun performAccessibilityAction(action:Int,arguments:Bundle?):Boolean=when(action){
        AccessibilityNodeInfo.AccessibilityAction.ACTION_EXPAND.id -> request(true)
        AccessibilityNodeInfo.AccessibilityAction.ACTION_COLLAPSE.id -> request(false)
        else -> super.performAccessibilityAction(action,arguments)
    }

    override fun onFocusChanged(focused:Boolean,direction:Int,previouslyFocusedRect:Rect?){
        super.onFocusChanged(focused,direction,previouslyFocusedRect)
        if(!focused)held=null
    }

    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        val value=when(event.keyCode){
            KeyEvent.KEYCODE_DPAD_LEFT -> false
            KeyEvent.KEYCODE_DPAD_RIGHT -> true
            KeyEvent.KEYCODE_ENTER,KeyEvent.KEYCODE_NUMPAD_ENTER,KeyEvent.KEYCODE_SPACE -> !isChecked
            else -> return super.dispatchKeyEvent(event)
        }
        when(event.action){
            KeyEvent.ACTION_DOWN -> if(event.repeatCount==0)
                held=KeyRequest(event.keyCode,event.downTime,revision(),value)
            KeyEvent.ACTION_UP -> {
                val key=held
                held=null
                if(!event.isCanceled && key?.code==event.keyCode && key.time==event.downTime &&
                    key.revision==revision())request(key.value)
            }
        }
        return true
    }
}
