package dev.leaf.runtime

import android.content.Context
import android.content.res.ColorStateList
import android.text.TextUtils
import android.view.KeyEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import androidx.core.view.ViewCompat
import kotlin.math.roundToInt

/** Native buttons are keyed by shared choice ID, not by child address/label. */
internal class LeafTabStrip(context:Context, private val revision:()->Long,
    private val select:(LeafTabStrip,Int)->Boolean):LinearLayout(context) {
    private val buttons=linkedMapOf<String,Button>()
    private var items=emptyList<ActionCommand>()
    private var selected=""
    private data class KeyRequest(val id:String,val code:Int,val time:Long,val revision:Long)
    private var held:KeyRequest?=null

    init {orientation=HORIZONTAL;importantForAccessibility=IMPORTANT_FOR_ACCESSIBILITY_YES}

    private fun makeButton(id:String):Button = object:Button(context) {
        override fun onInitializeAccessibilityNodeInfo(info:AccessibilityNodeInfo) {
            super.onInitializeAccessibilityNodeInfo(info)
            val index=items.indexOfFirst{it.id==id}
            if(index>=0)info.collectionItemInfo=AccessibilityNodeInfo.CollectionItemInfo.obtain(
                0,1,index,1,false,isSelected)
        }
    }.apply {
        isAllCaps=false
        minWidth=0;minimumWidth=0;minHeight=0;minimumHeight=0
        setSingleLine()
        ellipsize=TextUtils.TruncateAt.END
        val inset=(6*resources.displayMetrics.density).roundToInt()
        setPaddingRelative(inset,0,inset,0)
        isFocusableInTouchMode=true
        setOnFocusChangeListener { _,focused -> if(!focused && held?.id==id)held=null }
        setOnClickListener { if(buttons[id]===this) request(id) }
    }

    fun install(name:String,choices:List<ActionCommand>,selection:String,palette:List<Int>,enabled:Boolean){
        val focused=buttons.entries.firstOrNull{it.value.isFocused}?.key
        val oldIds=items.map{it.id}
        items=choices
        selected=selection
        contentDescription=name
        if(oldIds!=choices.map{it.id}){
            val next=choices.associateTo(linkedMapOf()){ it.id to (buttons[it.id] ?: makeButton(it.id)) }
            for((id,view) in buttons)if(id !in next)removeView(view)
            buttons.clear()
            buttons.putAll(next)
            for((index,button) in buttons.values.withIndex()){
                if(getChildAt(index)!==button){
                    if(button.parent===this)removeView(button)
                    addView(button,index,LayoutParams(0,LayoutParams.MATCH_PARENT,1f))
                }
            }
        }
        for(item in choices){
            val button=buttons.getValue(item.id)
            button.text=item.label
            button.isEnabled=enabled && !item.disabled
            button.isSelected=item.id==selection
            button.setTextColor(if(button.isEnabled)palette[2] else palette[3])
            button.backgroundTintList=ColorStateList.valueOf(if(button.isSelected)palette[9] else palette[1])
            ViewCompat.setStateDescription(button,if(button.isSelected)"已选中" else null)
        }
        if(focused!=null){
            val target=buttons[focused]?.takeIf {it.isEnabled}
            if(target!=null && !target.isFocused)target.requestFocus()
            else if(target==null)focusAccepted()
        }
    }

    override fun onInitializeAccessibilityNodeInfo(info:AccessibilityNodeInfo){
        super.onInitializeAccessibilityNodeInfo(info)
        info.collectionInfo=AccessibilityNodeInfo.CollectionInfo.obtain(1,items.size,false,
            AccessibilityNodeInfo.CollectionInfo.SELECTION_MODE_SINGLE)
    }

    fun focusAccepted():Boolean =
        (buttons[selected]?.takeIf {it.isEnabled} ?: buttons.values.firstOrNull{it.isEnabled})?.requestFocus()==true

    private fun request(id:String):Boolean {
        val i=items.indexOfFirst{it.id==id}
        return i>=0 && id!=selected && buttons[id]?.isEnabled==true && select(this,i)
    }

    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        val active=buttons.entries.firstOrNull{it.value.isFocused && it.value.isEnabled}?.key
        val code=event.keyCode
        val movement=code in listOf(KeyEvent.KEYCODE_DPAD_LEFT,KeyEvent.KEYCODE_DPAD_RIGHT,
            KeyEvent.KEYCODE_MOVE_HOME,KeyEvent.KEYCODE_MOVE_END)
        if(movement && active!=null){
            if(event.action==KeyEvent.ACTION_DOWN){
                val available=items.filter{buttons[it.id]?.isEnabled==true}
                val position=available.indexOfFirst{it.id==active}
                val next=when(code){
                    KeyEvent.KEYCODE_MOVE_HOME->available.first()
                    KeyEvent.KEYCODE_MOVE_END->available.last()
                    KeyEvent.KEYCODE_DPAD_LEFT->available[(position+available.size-1)%available.size]
                    else->available[(position+1)%available.size]
                }
                buttons[next.id]?.requestFocus()
            }
            return true
        }
        if(code==KeyEvent.KEYCODE_ENTER || code==KeyEvent.KEYCODE_NUMPAD_ENTER || code==KeyEvent.KEYCODE_SPACE){
            if(active==null){held=null;return super.dispatchKeyEvent(event)}
            if(event.action==KeyEvent.ACTION_DOWN && event.repeatCount==0)
                held=KeyRequest(active,code,event.downTime,revision())
            if(event.action==KeyEvent.ACTION_UP){
                val previous=held
                held=null
                if(!event.isCanceled && previous?.id==active && previous.code==code &&
                    previous.time==event.downTime && previous.revision==revision())request(active)
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }
}

/** The rail's children are the shared Stepper's ordinary native buttons. */
internal class LeafStepperRail(context:Context):FrameLayout(context) {
    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        val code=event.keyCode
        if(code !in listOf(KeyEvent.KEYCODE_DPAD_UP,KeyEvent.KEYCODE_DPAD_DOWN,
                KeyEvent.KEYCODE_MOVE_HOME,KeyEvent.KEYCODE_MOVE_END))return super.dispatchKeyEvent(event)
        val available=(0 until childCount).map{getChildAt(it)}.filter{it.isEnabled && it.isShown && it.isFocusable}
        val index=available.indexOf(findFocus())
        if(index<0)return super.dispatchKeyEvent(event)
        if(event.action==KeyEvent.ACTION_DOWN){
            val next=when(code){
                KeyEvent.KEYCODE_MOVE_HOME->available.first()
                KeyEvent.KEYCODE_MOVE_END->available.last()
                KeyEvent.KEYCODE_DPAD_UP->available[(index+available.size-1)%available.size]
                else->available[(index+1)%available.size]
            }
            next.isFocusableInTouchMode=true
            next.requestFocus()
        }
        return true
    }
}
