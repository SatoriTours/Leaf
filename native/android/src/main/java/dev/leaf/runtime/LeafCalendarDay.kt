package dev.leaf.runtime

import android.content.Context
import android.view.KeyEvent
import android.widget.Button

/** Selection and calendar arithmetic live in the shared owner, not the View. */
internal class LeafCalendarDay(context:Context,private val navigate:(LeafCalendarDay,Int)->Boolean):Button(context){
    var dateName=""
        private set

    fun describeDate(date:String,selected:Boolean){
        dateName=date
        contentDescription=date
        isSelected=selected
    }

    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        val action=when(event.keyCode){
            KeyEvent.KEYCODE_DPAD_UP->1
            KeyEvent.KEYCODE_DPAD_DOWN->2
            KeyEvent.KEYCODE_MOVE_HOME->3
            KeyEvent.KEYCODE_MOVE_END->4
            KeyEvent.KEYCODE_DPAD_LEFT->6
            KeyEvent.KEYCODE_DPAD_RIGHT->7
            KeyEvent.KEYCODE_PAGE_UP->8
            KeyEvent.KEYCODE_PAGE_DOWN->9
            else->0
        }
        if(action!=0 && isFocused && isEnabled && event.hasNoModifiers()){
            if(event.action==KeyEvent.ACTION_DOWN && event.repeatCount==0)navigate(this,action)
            return true
        }
        return super.dispatchKeyEvent(event)
    }
}
