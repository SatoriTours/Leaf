package dev.leaf.runtime

import android.content.Context
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.AbsListView
import android.widget.AdapterView
import android.widget.BaseAdapter
import android.widget.ListView
import android.widget.PopupWindow
import android.widget.TextView
import java.lang.ref.WeakReference
import kotlin.math.roundToInt

/** One command of the shared menu/dropdown contract: stable identity, visible
 * label and the current disabled state. The id is never derived from the row
 * index or from localized text. */
internal data class ActionCommand(val id:String,val label:String,val disabled:Boolean=false)

/** Place an anchored menu inside the trigger's own window bounds.
 *
 * [anchor] and [bounds] must come from the same window: View.getLocationInWindow
 * plus the root view size. Screen coordinates (getLocationOnScreen,
 * displayMetrics) are a different space, because the window manager offsets a
 * sub-window by its parent window's screen position. RTL is resolved here and
 * the window is shown with an absolute TOP|LEFT gravity, so the layout
 * direction cannot mirror the chosen x twice. Returns an empty rect when the
 * trigger has no usable geometry.
 */
internal fun actionMenuPlacement(anchor:Rect,bounds:Rect,minWidth:Int,rowHeight:Int,rows:Int,
    rtl:Boolean):Rect {
    if(anchor.isEmpty || bounds.isEmpty || anchor.width()<=0 || rowHeight<=0 || rows<=0)return Rect()
    val width=minOf(maxOf(anchor.width(),minWidth),bounds.width())
    val desired=minOf(rows,8)*rowHeight
    val below=bounds.bottom-anchor.bottom
    val above=anchor.top-bounds.top
    val flip=below<desired && above>below
    val height=minOf(desired,maxOf(rowHeight,if(flip)above else below))
    val x=(if(rtl)anchor.right-width else anchor.left).coerceIn(bounds.left,bounds.right-width)
    val y=(if(flip)anchor.top-height else anchor.bottom).coerceIn(bounds.top,bounds.bottom-height)
    return Rect(x,y,x+width,y+height)
}

/** The command list owns key handling itself, so Escape/Enter/navigation do not
 * depend on an OnKeyListener path that a popup window may bypass. */
private class CommandList(context:Context):ListView(context) {
    var onActionKey:((Int,KeyEvent)->Boolean)?=null
    override fun dispatchKeyEvent(event:KeyEvent):Boolean =
        onActionKey?.invoke(event.keyCode,event)==true || super.dispatchKeyEvent(event)
}

/** Native transient command list anchored to a real trigger view.
 *
 * A PopupWindow is a projection, not the owner of open/selection. The command
 * list is an owned snapshot taken at open: the caller's list is copied once and
 * later mutations cannot change a displayed row, its order or which id commits.
 * Only a committed enabled row calls [onSelected], exactly once, after the
 * window has retired. Back, Escape, an outside touch, trigger detach or an
 * explicit teardown close the projection without a business action; a later
 * stale row or key event is dropped. The component never moves focus outside
 * its own window and never touches another page's focus.
 */
internal class LeafActionPopup private constructor(
    private val anchor:View,
    commands:List<ActionCommand>,
    private val onSelected:(String)->Unit):View.OnAttachStateChangeListener {
    private val commands=commands
    private val density=anchor.resources.displayMetrics.density
    private val surface=theme(android.R.attr.colorBackground,Color.WHITE)
    private val foreground=theme(android.R.attr.textColorPrimary,Color.BLACK)
    private val muted=theme(android.R.attr.textColorTertiary,Color.GRAY)
    private var retired=false
    private var committed=false
    private var candidate=commands.indexOfFirst {!it.disabled}.coerceAtLeast(0)
    private val list=CommandList(anchor.context)
    private val rows=object:BaseAdapter() {
        override fun getCount()=commands.size
        override fun getItem(position:Int)=commands[position]
        override fun getItemId(position:Int)=position.toLong()
        override fun areAllItemsEnabled()=false
        override fun isEnabled(position:Int)=!commands[position].disabled
        override fun getView(position:Int,convert:View?,parent:ViewGroup):View {
            val row=(convert as? TextView) ?: TextView(parent.context).apply {
                gravity=Gravity.CENTER_VERTICAL
                setPadding((16*density).roundToInt(),(12*density).roundToInt(),
                    (16*density).roundToInt(),(12*density).roundToInt())
                minHeight=(48*density).roundToInt()
                layoutParams=AbsListView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT)
            }
            val command=commands[position]
            row.text=command.label
            row.tag=command.id
            row.isEnabled=!command.disabled
            row.setTextColor(if(command.disabled)muted else foreground)
            return row
        }
    }
    private val window=PopupWindow(list,ViewGroup.LayoutParams.WRAP_CONTENT,
        ViewGroup.LayoutParams.WRAP_CONTENT,true)

    init {
        list.apply {
            adapter=rows
            isFocusable=true
            isFocusableInTouchMode=true
            setBackgroundColor(surface)
            divider=ColorDrawable(Color.argb(34,0,0,0))
            dividerHeight=(1*density).roundToInt()
            (anchor.contentDescription ?: (anchor as? TextView)?.text)?.let {
                if(it.isNotEmpty())contentDescription=it
            }
            onItemClickListener=AdapterView.OnItemClickListener {_,_,position,_->commit(position)}
            onActionKey={code,event->key(code,event)}
        }
        window.apply {
            setBackgroundDrawable(ColorDrawable(surface))
            isOutsideTouchable=true
            isFocusable=true
            inputMethodMode=PopupWindow.INPUT_METHOD_NOT_NEEDED
            elevation=8f*density
            setTouchInterceptor {_,event->
                if(event.action==MotionEvent.ACTION_OUTSIDE){retire();true}else false
            }
            setOnDismissListener {retire()}
        }
        anchor.addOnAttachStateChangeListener(this)
    }

    val isShowing get()=!retired && window.isShowing

    /** Explicit host teardown: page leave, owner disposal and test hosts. */
    fun teardown(){retire()}

    override fun onViewAttachedToWindow(v:View){}
    override fun onViewDetachedFromWindow(v:View){retire()}

    private fun show():Boolean {
        val root=anchor.rootView
        val bounds=Rect(0,0,root.width,root.height)
        val origin=IntArray(2)
        anchor.getLocationInWindow(origin)
        val rect=actionMenuPlacement(Rect(origin[0],origin[1],origin[0]+anchor.width,
            origin[1]+anchor.height),bounds,(176*density).roundToInt(),(48*density).roundToInt(),
            commands.size,anchor.layoutDirection==View.LAYOUT_DIRECTION_RTL)
        if(rect.isEmpty)return false
        window.width=rect.width()
        window.height=rect.height()
        window.showAtLocation(anchor,Gravity.TOP or Gravity.LEFT,rect.left,rect.top)
        list.requestFocus()
        list.setSelection(candidate)
        return true
    }

    private fun commit(position:Int) {
        if(retired || committed || position !in commands.indices || commands[position].disabled)return
        val id=commands[position].id
        committed=true
        retire()
        onSelected(id)
    }

    private fun key(code:Int,event:KeyEvent):Boolean {
        if(retired)return false
        val usable=commands.indices.filter {!commands[it].disabled}
        if(usable.isEmpty())return false
        when(code) {
            KeyEvent.KEYCODE_BACK,KeyEvent.KEYCODE_ESCAPE->{
                if(event.action==KeyEvent.ACTION_UP)retire()
                return true
            }
            KeyEvent.KEYCODE_ENTER,KeyEvent.KEYCODE_DPAD_CENTER->{
                if(event.action==KeyEvent.ACTION_UP)commit(candidate)
                return true
            }
            KeyEvent.KEYCODE_DPAD_UP,KeyEvent.KEYCODE_DPAD_DOWN,KeyEvent.KEYCODE_MOVE_HOME,
            KeyEvent.KEYCODE_MOVE_END,KeyEvent.KEYCODE_PAGE_UP,KeyEvent.KEYCODE_PAGE_DOWN->{
                if(event.action!=KeyEvent.ACTION_DOWN)return true
                val at=usable.indexOf(candidate).coerceAtLeast(0)
                val next=when(code) {
                    KeyEvent.KEYCODE_MOVE_HOME->0
                    KeyEvent.KEYCODE_MOVE_END->usable.lastIndex
                    KeyEvent.KEYCODE_PAGE_UP->(at-8).coerceAtLeast(0)
                    KeyEvent.KEYCODE_PAGE_DOWN->(at+8).coerceAtMost(usable.lastIndex)
                    KeyEvent.KEYCODE_DPAD_UP->Math.floorMod(at-1,usable.size)
                    else->Math.floorMod(at+1,usable.size)
                }
                candidate=usable[next]
                list.setSelection(candidate)
                return true
            }
            else->return false
        }
    }

    private fun retire() {
        if(retired)return
        retired=true
        anchor.removeOnAttachStateChangeListener(this)
        synchronized(anchors) {if(anchors[anchor]?.get()===this)anchors.remove(anchor)}
        if(window.isShowing)window.dismiss()
    }

    private fun theme(attr:Int,fallback:Int):Int {
        val value=android.util.TypedValue()
        return if(anchor.context.theme.resolveAttribute(attr,value,true))value.data else fallback
    }

    companion object {
        /** Shared menu ceiling; the wire enforces the same bound. */
        private const val MaxCommands=64
        /** Dedupe only: the registry holds weak values, so it cannot keep a
         * trigger or a popup alive. A live popup is owned by its trigger's
         * attach listener until it retires. */
        private val anchors=java.util.WeakHashMap<View,WeakReference<LeafActionPopup>>()

        /** Open a command list anchored to a real trigger. Returns null, without
         * showing anything, when the contract is structurally unusable or the
         * trigger cannot host a window.
         *
         * The shared actionReason rule also bounds UTF-8 byte lengths and
         * rejects whitespace/NUL. That rule stays in the Nim wire/frame parse:
         * restating it with Kotlin's UTF-16 and whitespace semantics would be a
         * second, drifting validator. This widget only checks what it needs in
         * order to display and commit safely (non-empty id/label, unique ids,
         * the shared 64-command ceiling and at least one enabled row).
         */
        fun open(anchor:View,supplied:List<ActionCommand>,onSelected:(String)->Unit):LeafActionPopup? {
            val commands=supplied.toList()
            if(commands.isEmpty() || commands.size>MaxCommands)return null
            val ids=HashSet<String>()
            for(command in commands) {
                if(command.id.isEmpty() || command.label.isEmpty() || !ids.add(command.id))return null
            }
            if(commands.none {!it.disabled})return null
            if(anchor.windowToken==null || !anchor.isAttachedToWindow || !anchor.isShown)return null
            synchronized(anchors) {anchors.remove(anchor)}?.get()?.teardown()
            val popup=LeafActionPopup(anchor,commands,onSelected)
            synchronized(anchors) {anchors[anchor]=WeakReference(popup)}
            return try {
                if(popup.show())popup else discard(anchor,popup)
            } catch(error:RuntimeException) {
                discard(anchor,popup)
            }
        }

        private fun discard(anchor:View,popup:LeafActionPopup):LeafActionPopup? {
            synchronized(anchors) {if(anchors[anchor]?.get()===popup)anchors.remove(anchor)}
            popup.teardown()
            return null
        }
    }
}
