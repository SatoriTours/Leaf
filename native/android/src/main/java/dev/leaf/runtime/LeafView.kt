package dev.leaf.runtime

import android.app.Activity
import android.content.Context
import android.graphics.Typeface
import android.graphics.Rect
import android.util.TypedValue
import android.graphics.drawable.ColorDrawable
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.CompoundButton
import android.widget.ProgressBar
import android.widget.FrameLayout
import android.widget.PopupWindow
import android.widget.ScrollView
import android.widget.TextView
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.charset.CharacterCodingException
import kotlin.math.roundToInt

/** Platform views only. The managed Runtime owns all business descriptions and
 * callbacks. This class consumes incremental LAV1 ops and explicit DIP boxes. */
private class TooltipButton(context:Context):Button(context) {
    var onTooltipKey:((Int,KeyEvent)->Boolean)?=null
    override fun dispatchKeyEvent(event:KeyEvent):Boolean =
        onTooltipKey?.invoke(event.keyCode,event)==true || super.dispatchKeyEvent(event)
}

open class LeafView(context: Context, private val runtime: LeafRuntime) : FrameLayout(context) {
    private data class Op(val tag: Int, val handle: Long, val parent: Long, val index: Int,
                          val kind: Int, val enabled: Boolean, val click: Boolean,
                          val id: String, val label: String, val value: String = "", val hint: String = "",
                          val checked:Boolean=false,val progress:Double=0.0,
                          val list:ListMeta?=null,val row:RowBinding?=null,
                          val back:Boolean=false,val navigation:NavigationMeta?=null,val multiline:Boolean=false,val fontDip:Double?=null,val weight:Int?=null,val gallery:GalleryStyle?=null)
    private data class NavigationMeta(val router:Long,val history:Long,val current:Long,
                                      val previous:Long,val depth:Int,val binding:Long)
    /** Captured accepted identity; no platform history or business callback. */
    class BackRequest internal constructor(internal val session:Long,internal val mount:Long,
        internal val handle:Long,internal val revision:Long,internal val binding:Long,
        internal val router:Long,internal val history:Long,internal val current:Long,
        internal val previous:Long,internal val depth:Int,internal val request:Long)
    private data class ListMeta(val source:Long,val count:Int,val mode:Int,val height:Double,
                                val estimate:Double,val overscan:Int)
    private data class RowBinding(val list:Long,val source:Long,val index:Int,val key:String)
    private data class Projection(val handle:Long,val source:Long,val token:Long,val offset:Double,
                                  val total:Double,val height:Double,val first:Int,val finish:Int,val protected:List<Int>)
    private data class Box(val handle: Long, val values: DoubleArray)
    private data class Effect(val kind: Int, val value: String, val checked: Int,
                              val anchor: Int, val caret: Int, val force: Boolean)
    private data class Write(val handle: Long, val binding: Long, val effects: List<Effect>)
    private data class FieldLink(val handle:Long,val label:Long,val invalid:Boolean,val help:String)
    private data class MessagePlacement(val handle:Long,val offset:Double,val unread:Int)
    private data class Frame(val session: Long, val mount: Long, val revision: Long,
                             val ops: List<Op>, val boxes: List<Box>, val writes: List<Write>,
                             val lists:List<Projection>,val palette:List<Int>,val fields:List<FieldLink>,
                             val message:MessagePlacement?=null)
    private data class Plan(val frame: Frame, val specs: LinkedHashMap<Long, Op>,
                            val created: Map<Long, View>,val intents:Map<Long,Long>)
    private data class Candidate(val page:Frame,val modal:Frame?,val closable:Boolean,val dockRight:Boolean,
                                 val popup:PopoverFrame?=null)
    private data class PopoverFrame(val root:Long,val trigger:Long,val x:Double,val y:Double,val body:Frame?)
    private data class PopoverPlan(val frame:PopoverFrame,val surface:LeafView?,val detail:Plan?)
    internal data class PopoverTarget(val root:Long,val session:Long,val mount:Long,val revision:Long)
    private data class WindowPlan(val window:LeafDialogWindow,val frame:Frame)
    private data class VisualUpdate(val handle:Long,val sample:Int)
    private data class Focus(val handle:Long,val edit:FocusedEdit?)
    private data class DialogRollback(val page:Focus?,val modal:Focus?,val popup:Focus?,val trigger:Long)
    private var dialog:LeafDialogWindow?=null
    private var modalOwner:LeafView?=null
    private var popupOwner:LeafView?=null
    private var popupPanel:LeafView?=null
    private var popupRoot=0L
    private var popupTrigger=0L
    private var preparedPopup:PopoverPlan?=null
    private var tabExit=0
    private var tabHeld=false
    private var selectKeyHeld=0
    private var escapeTarget:PopoverTarget?=null
    private var candidateDialog:WindowPlan?=null
    private var rollbackDialog:DialogRollback?=null
    private var lastClick=0L
    private var restoreTrigger=0L
    private var isolation:Pair<Int,Int>?=null
    private var publishing=false
    private var dialogFault=false
    internal var dialogVisibilityListener:(()->Unit)?=null
    internal var popoverVisibilityListener:(()->Unit)?=null
    internal var imeVisibleForPopover:()->Boolean={false}
    internal fun hasDialog()=dialog!=null
    internal fun hasPopover()=popupPanel!=null
    internal fun cancelPopoverKeys() {escapeTarget=null;tabHeld=false}
    private fun permitsFacts() = !publishing && !dialogFault &&
        when {
            modalOwner!=null -> modalOwner!!.let {!it.publishing && !it.dialogFault && it.dialog?.surface===this}
            popupOwner!=null -> popupOwner!!.let {!it.publishing && !it.dialogFault && it.popupPanel===this}
            else -> dialog==null
        }
    private fun accepted(result:Boolean):Boolean {
        if(result) runtime.notifyWake()
        return result
    }
    private fun acceptedCount(result:Int):Int {
        if(result>=0) runtime.notifyWake()
        return result
    }
    private fun nextSequence():Long {
        (modalOwner ?: popupOwner)?.let {return it.nextSequence()}
        check(sequence!=Long.MAX_VALUE) {"Leaf event sequence exhausted"}
        return ++sequence
    }
    private val views = LinkedHashMap<Long, View>()
    // Remember per-instance theme values without retaining discarded/prepared Views.
    private data class ThemeFont(val px:Float,val face:Typeface?)
    private val themeFonts = java.util.WeakHashMap<View,ThemeFont>()
    @android.annotation.TargetApi(28)
    private object WeightedFace {
        fun from(theme:Typeface?,weight:Int):Typeface =
            Typeface.create(theme,weight,theme?.isItalic ?: false)
    }
    private var palette=emptyList<Int>()
    private var fieldLinks=emptySet<FieldLink>()
    // A configuration ticket contains no View, Context, Editable or draft text.
    internal data class EditorFocus(val nodeId:String,val start:Int,val end:Int)
    internal fun editorFocus():EditorFocus? {
        dialog?.takeIf {it.dockRight}?.let {return it.surface.editorFocus()}
        val e=findFocus() as? LeafEditText ?: return null
        val id=e.tag as? String ?: return null
        return EditorFocus(id,e.selectionStart,e.selectionEnd)
    }
    internal fun restoreEditorFocus(ticket:EditorFocus) {
        dialog?.takeIf {it.dockRight}?.let {it.surface.restoreEditorFocus(ticket);return}
        val e=views.values.firstOrNull {it is LeafEditText && it.tag==ticket.nodeId} as? LeafEditText ?: return
        if(e.isEnabled && e.requestFocus())e.select(ticket.start,ticket.end)
    }
    private data class FocusedEdit(val handle:Long,val binding:Long,val start:Int,val end:Int)
    private var stagedFocus:FocusedEdit?=null
    private fun focusedEdit():FocusedEdit? {
        val editor=findFocus() as? LeafEditText ?: return null
        val handle=views.entries.firstOrNull {it.value===editor}?.key ?: return null
        return FocusedEdit(handle,editor.binding,editor.selectionStart,editor.selectionEnd)
    }
    private val systemBackground=background
    private var themedRoot=false
    private var specs = linkedMapOf<Long, Op>()
    private var prepared: Plan? = null
    private var preparedVisual: List<VisualUpdate>? = null
    private var preparedVisualRevision = 0L
    private var session = 0L
    private var eventMount = 0L
    private var observedRevision = 0L
    private var sequence = 0L
    private var editorsActive = false
    private data class Protection(val binding:Long,val reasons:Int)
    private val protection = LinkedHashMap<Long,Protection>()
    private var attemptIntents=emptyMap<Long,Long>()
    var activityMount: Long = 0L
        internal set(value) {field=value;dialog?.surface?.activityMount=value;popupPanel?.activityMount=value}
    private val density get() = resources.displayMetrics.density.toDouble()

    private fun parse(bytes: ByteArray,offset:Int=0,length:Int=bytes.size): Frame {
        require(bytes.size in 36..67108864)
        val b = ByteBuffer.wrap(bytes,offset,length).order(ByteOrder.LITTLE_ENDIAN)
        fun int(): Int { require(b.remaining() >= 4); return b.int }
        fun long(): Long { require(b.remaining() >= 8); return b.long }
        fun number():Double {require(b.remaining()>=8);return b.double.also {require(it.isFinite())}}
        fun string(): String {
            val n = int(); require(n in 0..1048576 && n <= b.remaining())
            val data = ByteArray(n); b.get(data)
            return NativeBridge.decodeUtf8(data)
        }
        val magic = int(); require(magic in listOf(0x3156414c,0x3256414c,0x3356414c,0x3456414c,0x3556414c,0x3656414c,0x3756414c,0x3856414c,0x3956414c,0x4156414c,0x4256414c,0x4356414c,0x4656414c,0x4756414c,0x4856414c,0x4956414c))
        val messagePlane=magic==0x4856414c || magic==0x4956414c
        val editors = magic != 0x3156414c
        // ABI15 (LAVF, API 26-27) and ABI16 (LAVG, API 28+) add the bounded
        // menu trigger payload. ABI16 is the complementary-weight branch.
        val actions = magic==0x4656414c || magic==0x4756414c || messagePlane
        val p2=magic==0x4256414c || magic==0x4356414c || actions
        val gallery = p2 || magic==0x3956414c || magic==0x4156414c
        val weights = magic==0x4356414c || magic == 0x3856414c || magic==0x4156414c || magic==0x4756414c || magic==0x4956414c
        require(!weights || AndroidViewsBridge.MAX_VIEWS_ABI >= 8)
        require(!actions || AndroidViewsBridge.MAX_ACTION_ABI >= 15)
        val sizes = magic == 0x3756414c || weights || gallery
        val modeField = magic == 0x3656414c || sizes
        val navigation = magic == 0x3556414c || modeField
        val controls = magic == 0x3356414c || magic == 0x3456414c || navigation
        val lists=magic==0x3456414c || navigation
        val sid = long(); val mount = long(); val revision = long()
        val count = int(); val geometryCount = int()
        require(count in 0..40064 && geometryCount in 0..10000)
        val ops = ArrayList<Op>(count)
        var images=0
        repeat(count) {
            val tag = int(); val handle = long(); val parent = long(); val index = int()
            val kind = int(); val enabled = int(); val click = int()
            require(tag in 0..3 && handle != 0L && index >= 0 && kind in 0..(if(actions)13 else if(navigation)12 else 11))
            require(enabled in 0..1 && click in 0..1)
            val id = string(); val label = string()
            val value = if (editors) string() else ""
            val hint = if (editors) string() else ""
            val checked=if(controls) int() else 0
            require(checked in 0..1)
            val progress=if(controls) { require(b.remaining()>=8); b.double } else 0.0
            require(progress.isFinite() && progress in 0.0..100.0)
            var list:ListMeta?=null
            var row:RowBinding?=null
            if(lists) {
                val hasList=int();require(hasList in 0..1)
                if(hasList==1) {
                    val source=long();val count=int();val mode=int()
                    val height=number();val estimate=number();val overscan=int()
                    require(source!=0L && count in 0..100_000 && mode in 0..1 &&
                        (if(mode==0)height>0 && height<=1_000_000 else height==0.0) &&
                        estimate>0 && estimate<=1_000_000 && overscan in 0..32)
                    list=ListMeta(source,count,mode,height,estimate,overscan)
                }
                val hasRow=int();require(hasRow in 0..1)
                if(hasRow==1) {
                    val listHandle=long();val source=long();val itemIndex=int();val key=string()
                    require(listHandle!=0L && source!=0L && itemIndex>=0)
                    row=RowBinding(listHandle,source,itemIndex,key)
                }
            }
            val back=if(navigation)int() else 0
            val hasNavigation=if(navigation)int() else 0
            require(back in 0..1 && hasNavigation in 0..1)
            val nav=if(hasNavigation==1) {
                val router=long();val history=long();val current=long();val previous=long()
                val depth=int();val binding=long()
                require(router!=0L && history!=0L && current!=0L && binding!=0L && depth in 1..10000)
                require(if(depth==1)previous==0L else previous!=0L &&
                    java.lang.Long.compareUnsigned(previous,current)<0)
                NavigationMeta(router,history,current,previous,depth,binding)
            } else null
            if(tag in 0..1)require((kind==12)==(nav!=null) && (back==0 || kind==12))
            val multiline=modeField && kind==4 && tag in 0..1 && int().also {require(it in 0..1)}==1
            val font = if(sizes && kind in 2..4 && tag in 0..1) number().also {
                require(it==0.0 || it in 1.0..256.0)
            }.takeUnless {it==0.0} else null
            val weight = if(weights && kind in 2..4 && tag in 0..1) int().also {
                require(it==0 || it==400 || it==500 || it==600 || it==700)
            }.takeUnless {it==0} else null
            val ui=if(gallery && tag in 0..1)GalleryStyle.read(kind,p2,actions,::int,::number,::long,::string) {
                val n=int();require(n in 0..8388608 && n<=b.remaining())
                if(n>0)require(++images<=64)
                ByteArray(n).also {b.get(it)}
            } else null
            ops += Op(tag, handle, parent, index, kind, enabled == 1, click == 1, id, label, value, hint,checked==1,progress,list,row,back==1,nav,multiline,font,weight,ui)
        }
        val boxes = ArrayList<Box>(geometryCount)
        repeat(geometryCount) {
            val handle = long(); require(b.remaining() >= 64)
            val numbers = DoubleArray(8) { b.double }
            require(numbers.all { it.isFinite() } && numbers[2] >= 0 && numbers[3] >= 0 &&
                    numbers[6] >= 0 && numbers[7] >= 0)
            boxes += Box(handle, numbers)
        }
        val writes = arrayListOf<Write>()
        if (editors) {
            val n = int(); require(n in 0..10000)
            repeat(n) {
                val handle = long(); val binding = long(); val count = int()
                require(handle != 0L && binding > 0 && count in 0..3)
                val effects = arrayListOf<Effect>()
                repeat(count) {
                    val kind = int(); val value = string(); val checked = int()
                    val anchor = int(); val caret = int(); val force = int()
                    require(kind in 0..3 && checked in 0..(if(gallery && kind==2)4 else 1) && anchor >= 0 && caret >= 0 && force in 0..1)
                    effects += Effect(kind, value, checked, anchor, caret, force == 1)
                }
                writes += Write(handle, binding, effects)
            }
        }
        val projections=arrayListOf<Projection>()
        if(lists) {
            val n=int();require(n in 0..10000)
            repeat(n) {
                val handle=long();val source=long();val token=long()
                val offset=number();val total=number();val height=number()
                val first=int();val finish=int();val protectedCount=int()
                require(handle!=0L && source!=0L && token!=0L && offset>=0 && total>=0 && height>=0 &&
                    offset<=(total-height).coerceAtLeast(0.0) && first>=0 && finish>=first && protectedCount in 0..10000)
                val protected=List(protectedCount) {int().also {require(it>=0)}}
                projections+=Projection(handle,source,token,offset,total,height,first,finish,protected)
            }
        }
        val palette=if(gallery)List(10){int()} else emptyList()
        val fields=if(gallery)List(int().also {require(it in 0..10000)}) {
            FieldLink(long(),long(),int().also {require(it in 0..1)}==1,string())
        } else emptyList()
        val message=if(messagePlane)MessagePlacement(long(),number(),int()).also {
            require(it.handle!=0L && it.offset>=0.0 && it.unread in 0..256)
        } else null
        require(!b.hasRemaining())
        return Frame(sid, mount, revision, ops, boxes, writes,projections,palette,fields,message)
    }

    private fun parseCandidate(bytes:ByteArray):Candidate {
        check(bytes.size in 4..64*1024*1024)
        val b=ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val envelope=b.int
        if(envelope==0x4f50414c){ // LAPO: accepted identity and local anchored placement
            check(bytes.size>=44+36)
            val pageSize=b.int
            val bodySize=b.int
            val root=b.long;val trigger=b.long
            val x=b.double;val y=b.double
            check(pageSize in 36..bytes.size-44 && bodySize==bytes.size-44-pageSize &&
                (bodySize==0 || bodySize>=36) && root!=0L && trigger!=0L && root!=trigger &&
                x.isFinite() && y.isFinite() && x in 0.0..1_048_576.0 && y in 0.0..1_048_576.0)
            val magic=b.getInt(44)
            check(magic==0x4656414c || magic==0x4756414c)
            val page=parse(bytes,44,pageSize)
            val body=if(bodySize==0)null else {
                check(b.getInt(44+pageSize)==magic)
                parse(bytes,44+pageSize,bodySize).also {
                    check(it.session==page.session && it.mount==page.mount && it.revision==page.revision &&
                        page.boxes.size+it.boxes.size<=10000)
                    val main=page.boxes.mapTo(hashSetOf()){box->box.handle}
                    check(it.boxes.none {box->box.handle in main})
                }
            }
            return Candidate(page,null,false,false,PopoverFrame(root,trigger,x,y,body))
        }
        if(envelope!=0x4d44414c)return Candidate(parse(bytes),null,false,false) // LADM
        check(bytes.size>=16)
        val pageSize=b.int
        val modalSize=b.int
        val flags=b.int
        check(flags in 0..3 && pageSize in 36..bytes.size-16 && modalSize>=36 &&
            modalSize==bytes.size-16-pageSize)
        val magic=b.getInt(16)
        check(magic in listOf(0x4656414c,0x4756414c) && b.getInt(16+pageSize)==magic)
        val page=parse(bytes,16,pageSize)
        val modal=parse(bytes,16+pageSize,modalSize)
        check(page.session!=0L && page.mount!=0L && page.session==modal.session &&
            page.mount==modal.mount && page.revision==modal.revision &&
            page.boxes.size+modal.boxes.size<=10000)
        val pageHandles=page.boxes.mapTo(hashSetOf()){it.handle}
        check(modal.boxes.none {it.handle in pageHandles})
        return Candidate(page,modal,flags and 1!=0,flags and 2!=0)
    }

    private fun parseVisual(bytes:ByteArray): Pair<List<VisualUpdate>, Long> {
        check(bytes.size>=32 && bytes.size<=64*1024*1024)
        val b=ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        check(b.int==0x4a56414c) // LAVJ: accepted visual increment only
        check(b.remaining()>=28)
        val sid=b.long;val mount=b.long;val revision=b.long
        check(sid!=0L && mount!=0L && revision>0L)
        val count=b.int
        check(count in 1..10000 && b.remaining()==count*12)
        check(dialog==null && popupPanel==null && popupRoot==0L && popupTrigger==0L)
        check(sid==session && mount==eventMount && revision>observedRevision)
        val updates=ArrayList<VisualUpdate>(count)
        val seen=HashSet<Long>(count)
        repeat(count){
            val handle=b.long;val sample=b.int
            check(handle!=0L && seen.add(handle))
            val op=specs[handle] ?: error("visual handle is not mounted")
            val view=views[handle] ?: error("visual view is not mounted")
            check(op.row==null)
            val role=op.gallery?.role ?: error("visual role is missing")
            when(role){
                GalleryStyle.SKELETON->check(sample in 500..1000)
                GalleryStyle.SPINNER,GalleryStyle.RAIL->{
                    check(view is TextView)
                    check(sample in 0..360)
                }
                else->error("visual role is not animated")
            }
            updates.add(VisualUpdate(handle,sample))
        }
        check(!b.hasRemaining())
        return Pair(updates,revision)
    }

    /** This first host supports one unambiguous navigation container. Multiple
     * eligible stacks leave system back to the Activity instead of guessing. */
    fun canNavigateBack():Boolean = permitsFacts() && (specs.values.filter {it.kind==12}.singleOrNull()?.let {
        it.enabled && it.back && (it.navigation?.depth ?: 0)>1
    } ?: false)

    fun beginBack():BackRequest? {
        if(!canNavigateBack())return null
        val op=specs.values.single {it.kind==12}
        val nav=checkNotNull(op.navigation)
        val request=BackRequest(session,eventMount,op.handle,observedRevision,nav.binding,
            nav.router,nav.history,nav.current,nav.previous,nav.depth,runtime.nextBackRequest())
        return if(backFact(request,0))request else null
    }
    fun cancelBack(request:BackRequest):Boolean = backFact(request,1)
    fun confirmBack(request:BackRequest):Boolean = backFact(request,2)
    private fun backFact(request:BackRequest,phase:Int):Boolean {
        if(phase!=1 && (!permitsFacts() || hasPopover()))return false
        return accepted(AndroidViewsBridge.back(runtime.owner,activityMount,request.session,request.mount,
            request.handle,nextSequence(),request.revision,request.binding,request.request,
            request.router,request.history,request.current,request.previous,request.depth,phase))
    }

    private fun checkManualSize(view:View) {
        check(view is TextView && view.autoSizeTextType==TextView.AUTO_SIZE_TEXT_TYPE_NONE) {
            "explicit font_size conflicts with Android auto-size"
        }
    }
    private fun properties(view: View, op: Op, previous:Op?=null) {
        if(view is TextView && op.fontDip!=previous?.fontDip) {
            if(op.fontDip!=null) view.setTextSize(TypedValue.COMPLEX_UNIT_DIP,op.fontDip.toFloat())
            else view.setTextSize(TypedValue.COMPLEX_UNIT_PX,themeFonts.getValue(view).px)
        }
        if(view is TextView && op.weight!=previous?.weight) {
            val theme = if(previous==null) view.typeface else themeFonts.getValue(view).face
            view.typeface = op.weight?.let { WeightedFace.from(theme,it) } ?: theme
        }
        if(view is LeafEditText)view.setEnabledByFrame(op.enabled,op.id.endsWith("/k:8:p3-color/k:8:hex-edit"))
        else view.isEnabled=op.enabled
        view.tag = op.id
        if (view is LeafEditText) {
            view.hint=op.hint
            if(view !is LeafDocumentEditor)view.inspection(op.gallery?.role==GalleryStyle.READONLY_ANSWER ||
                op.gallery?.timeReadOnly==true,op.value)
        }
        else if (view is TextView) view.text = op.label
        if(view is ProgressBar && op.kind==7) {
            view.max=10000
            view.progress=(op.progress*100).roundToInt()
        }
        // Each listener closes only over its opaque handle. Metadata is read
        // from the current binding; an old detached LeafView keeps its old epoch.
        val x=op.gallery?.role==GalleryStyle.DIALOG_CLOSE
        val pop=op.gallery?.role
        val popButton=pop==GalleryStyle.POPOVER_TRIGGER || pop==GalleryStyle.POPOVER_CLOSE || pop==GalleryStyle.SELECT_TRIGGER
        if (op.kind == 3 && (op.click || x || popButton)) view.setOnClickListener {
            if (views[op.handle] !== view || !op.enabled || activityMount==0L || !permitsFacts())
                return@setOnClickListener
            if(op.gallery?.role==GalleryStyle.CAROUSEL_BUTTON){
                val carousel=specs[op.parent]?.parent ?: return@setOnClickListener
                val holder=views[carousel] as? LeafCarousel ?: return@setOnClickListener
                carouselFact(carousel,holder,view,LeafCarouselCommand.TAP)
                return@setOnClickListener
            }
            if(op.gallery?.role==GalleryStyle.MESSAGE_HISTORY){
                if(editorsActive && view.isShown && view.isAttachedToWindow)
                    accepted(AndroidViewsBridge.messageHistory(runtime.owner,activityMount,session,eventMount,op.handle,
                        nextSequence(),observedRevision,observedRevision,op.gallery.history))
                return@setOnClickListener
            }
            if(popButton){
                if(pop in listOf(GalleryStyle.POPOVER_TRIGGER,GalleryStyle.SELECT_TRIGGER) && op.handle==popupTrigger)sendPopover(0)
                if(pop==GalleryStyle.POPOVER_CLOSE)popupOwner?.sendPopover(3)
                return@setOnClickListener
            }
            if(x){
                modalOwner?.let { owner -> owner.dialog?.let { window ->
                    owner.dialogTarget(window)?.let {owner.dismissFact(window,it,1)}
                }}
                return@setOnClickListener
            }
            // A menu trigger asks the native owner to validate the accepted
            // frame and open the transient list; it is not a business click yet.
            if (op.gallery?.role in listOf(GalleryStyle.MENU_TRIGGER,GalleryStyle.WORKSPACE_MENU)) { menuFact(op.handle); return@setOnClickListener }
            if (op.gallery?.role == GalleryStyle.TOAST_CLOSE) {
                val live=specs[op.handle]?.gallery ?: return@setOnClickListener
                if(live.role!=GalleryStyle.TOAST_CLOSE)return@setOnClickListener
                if(view.isFocused)pendingToastFocus=live.toastFallback to op.handle
                rememberToastFired(op.handle,live.toastGeneration)
                cancelToast(op.handle)
                toastFact(op.handle,live.toastGeneration,0)
                return@setOnClickListener
            }
            val galleryRow=isGalleryVirtualRow(op.handle)
            if(galleryRow && (!view.isShown || !view.isAttachedToWindow))return@setOnClickListener
            val calendarAction=op.gallery?.role==GalleryStyle.CALENDAR_DAY ||
                specs[op.parent]?.gallery?.role==GalleryStyle.CALENDAR ||
                specs[specs[op.parent]?.parent ?: 0L]?.gallery?.role==GalleryStyle.CALENDAR
            if(calendarAction && (!editorsActive || !view.isShown || !view.isAttachedToWindow))
                return@setOnClickListener
            val binding=if(op.gallery?.role==GalleryStyle.COMMAND_ITEM || isStepperAction(op.handle) || galleryRow || calendarAction)
                observedRevision else 1L
            if(accepted(AndroidViewsBridge.event(runtime.owner,activityMount,session,eventMount,
                op.handle,nextSequence(),observedRevision,binding,0)) && modalOwner==null && popupOwner==null)lastClick=op.handle
        } else if(view !is android.widget.AdapterView<*>) {
            view.setOnClickListener(null)
            if (view !is LeafEditText && view !is CompoundButton) view.isClickable = false
        }
    }
    private fun isGalleryVirtualRow(handle:Long):Boolean {
        var op=specs[handle]
        while(op!=null){
            val list=op.row?.list
            if(list!=null)return specs[list]?.gallery?.role==GalleryStyle.DATA_VIRTUAL
            op=specs[op.parent]
        }
        return false
    }
    private fun isStepperAction(handle:Long):Boolean {
        val parent=specs[specs[handle]?.parent] ?: return false
        if(parent.gallery?.role==GalleryStyle.STEPPER_RAIL)return true
        return parent.kind==1 && parent.id.endsWith("/k:12:step-actions") &&
            specs.values.any{it.parent==parent.parent && it.gallery?.role==GalleryStyle.STEPPER_RAIL}
    }

    private fun tabFact(handle:Long,view:LeafTabStrip,index:Int):Boolean {
        if(views[handle]!==view || activityMount==0L || !editorsActive || !permitsFacts())return false
        return accepted(AndroidViewsBridge.tab(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,observedRevision,index))
    }
    private fun dataFact(handle:Long,view:View,epoch:Long,action:Int,index:Int):Boolean {
        if(views[handle]!==view || activityMount==0L || !editorsActive || !permitsFacts() ||
            observedRevision!=epoch || !view.isShown || !view.isEnabled || !view.isAttachedToWindow)return false
        return accepted(AndroidViewsBridge.data(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),epoch,epoch,action,index))
    }

    private fun splitFact(handle:Long,view:LeafDivider,epoch:Long,ratio:Int):Boolean {
        if(views[handle]!==view || activityMount==0L || !editorsActive || !permitsFacts() ||
            observedRevision!=epoch || !view.isShown || !view.isAttachedToWindow)return false
        return accepted(AndroidViewsBridge.split(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),epoch,epoch,ratio))
    }

    private fun create(op: Op, colors:List<Int>, measuring:Boolean=false): View {
        val view = when (op.kind) {
            0, 1, 12 -> if(op.gallery?.role==GalleryStyle.CAROUSEL)
                LeafCarousel(context){root,origin,kind->carouselFact(op.handle,root,origin,kind)}
            else if(op.gallery?.role==GalleryStyle.CHOICE_LIST)LeafSelectList(context){v,key->
                popupOwner?.selectChoice(this,v,key)==true
            }
            else if(op.gallery?.role==GalleryStyle.WORKSPACE)
                LeafWorkspace(context){origin,action,x,y->workspaceFact(op.handle,origin,action,x,y)}
            else if(op.gallery?.role==GalleryStyle.MESSAGE_VIEWPORT)
                LeafMessageViewport(context,{v,offset->messageScrollFact(op.handle,v,offset)},
                    {v,count->messageUnreadFact(op.handle,v,count)})
            else if(op.gallery?.role==GalleryStyle.COMMAND_SCROLL)ScrollView(context).apply {
                isVerticalScrollBarEnabled=true
                scrollBarStyle=View.SCROLLBARS_INSIDE_OVERLAY
                overScrollMode=View.OVER_SCROLL_IF_CONTENT_SCROLLS
            } else if(op.gallery?.role==GalleryStyle.STEPPER_RAIL)LeafStepperRail(context)
                else if(op.gallery?.role in GalleryStyle.P5_SCROLL..GalleryStyle.TOOLBAR_SCROLL)
                    LeafP5Viewport(context,op.gallery?.role==GalleryStyle.TOOLBAR_SCROLL)
                else FrameLayout(context)
            2 -> when(op.gallery?.role){
                GalleryStyle.IMAGE->GalleryPicture(context)
                GalleryStyle.COLOR_PREVIEW->LeafColorPreview(context)
                GalleryStyle.DOC_GUTTER->LeafDocumentGutter(context)
                else->TextView(context)
            }
            3 -> when(op.gallery?.role){
                GalleryStyle.TOOLTIP->TooltipButton(context)
                GalleryStyle.CAROUSEL_BUTTON->LeafCarouselButton(context)
                GalleryStyle.CALENDAR_DAY->LeafCalendarDay(context){v,key->calendarFact(op.handle,v,key)}
                else->Button(context)
            }
            4 -> if(op.gallery?.role in GalleryStyle.DOC_TEXT..GalleryStyle.DOC_DIFF)
                LeafDocumentReader(context){reader,range->documentLinkFact(op.handle,reader,range)}
            else if(op.gallery?.role==GalleryStyle.DOC_EDITOR)
                LeafDocumentEditor(context){editor,kind,phase->inputFact(op.handle,editor,kind,phase)}
            else if(op.gallery?.role==GalleryStyle.COMBO_QUERY)
                LeafEditText(context,false,namedRole=GalleryStyle.COMBO_QUERY,
                    namedSubmit={v,key->if(views[op.handle]===v && v.isFocused)selectKey(key) else false}) { view,kind,phase->
                    inputFact(op.handle,view,kind,phase)
                }
            else if(GalleryStyle.namedEdit(op.gallery?.role))
                LeafEditText(context,false,namedRole=checkNotNull(op.gallery).role,
                    namedSubmit={view,code->structuredFact(op.handle,view,code)}) {view,kind,phase->
                    inputFact(op.handle,view,kind,phase)
                }
            else LeafEditText(context,op.multiline,op.gallery?.role==GalleryStyle.COMMAND_QUERY) { view, kind, phase -> inputFact(op.handle, view, kind, phase) }
            5 -> if(op.gallery?.role==GalleryStyle.STAR)
                LeafRatingStar(context){v,binding,value->checkedFact(op.handle,v,binding,value)}
            else if(op.gallery?.role==GalleryStyle.DISCLOSURE_TRIGGER)
                LeafDisclosureButton(context,{observedRevision}) {view,binding,value->checkedFact(op.handle,view,binding,value)}
            else if((op.gallery?.tri ?: -1)>=0) LeafTriCheck(context) { view,binding,value ->
                if(views[op.handle]!==view || activityMount==0L || !permitsFacts())false
                else accepted(AndroidViewsBridge.checkState(runtime.owner,activityMount,session,eventMount,op.handle,
                    nextSequence(),observedRevision,binding,value))
            } else if(op.gallery?.role==GalleryStyle.RADIO) LeafRadio(context) {view,binding,value -> checkedFact(op.handle,view,binding,value)}
              else if(op.gallery?.role==GalleryStyle.TOGGLE) LeafToggle(context) {view,binding,value -> checkedFact(op.handle,view,binding,value)}
              else LeafCheckBox(context) { view,binding,value -> checkedFact(op.handle,view,binding,value) }
            6 -> LeafSwitch(context) { view,binding,value -> checkedFact(op.handle,view,binding,value) }
            7 -> ProgressBar(context,null,android.R.attr.progressBarStyleHorizontal).apply { isIndeterminate=false }
            8 -> if(op.gallery?.role==GalleryStyle.RANGE)LeafRangeBar(context){v,value->rangeFact(op.handle,v,value)}
            else if(op.gallery?.role==GalleryStyle.TAB_STRIP)
                LeafTabStrip(context,{observedRevision}) {view,index->tabFact(op.handle,view,index)}
            else if(op.gallery?.role==GalleryStyle.DIVIDER)
                LeafDivider(context,{observedRevision}) {view,epoch,ratio->splitFact(op.handle,view,epoch,ratio)}
            else if(op.gallery?.role in listOf(GalleryStyle.DATA_LIST,GalleryStyle.DATA_TREE))
                LeafDataList(context,{observedRevision}) {view,epoch,action,index->dataFact(op.handle,view,epoch,action,index)}
            else if(op.gallery?.role==GalleryStyle.DATA_REPORT)
                LeafDataReport(context,{observedRevision}) {view,epoch,action,index->dataFact(op.handle,view,epoch,action,index)}
            else TextView(context)
            9 -> View(context).apply {
                val a=context.obtainStyledAttributes(intArrayOf(android.R.attr.listDivider))
                try { background=a.getDrawable(0) } finally { a.recycle() }
            }
            10 -> ProgressBar(context).apply { isIndeterminate=true }
            11 -> LeafRecyclerView(context) {view,offset -> scrollFact(op.handle,view,offset)}
            13 -> {check(op.gallery?.role==GalleryStyle.CHART);LeafChart(context)}
            else -> error("Leaf Android kind is not implemented: ${op.kind}")
        }
        if(!measuring && view is TextView && op.kind in 2..4) themeFonts[view]=ThemeFont(view.textSize,view.typeface)
        if(op.fontDip!=null) checkManualSize(view)
        properties(view, op)
        op.gallery?.apply(view,op.label,colors)
        if(view is LeafDocumentReader)view.install(op.value,checkNotNull(op.gallery?.document),colors)
        if(view is LeafDocumentEditor)view.planDocument(op.value,checkNotNull(op.gallery?.document),colors)
        view.onFocusChangeListener = OnFocusChangeListener { _, _ -> protectionFact(op.handle,view) }
        if(op.gallery?.role==GalleryStyle.TOOLTIP)wireTooltip(view,op)
        return view
    }

    fun measureNative(bytes: ByteArray, width: Double, height: Double): DoubleArray {
        require(width.isFinite() && height.isFinite() && width >= 0 && height >= 0)
        val frame=parse(bytes)
        val op = frame.ops.single()
        val view = create(op,frame.palette,measuring=true) // Detached themed prototype; never a visible setter.
        if (view is LeafEditText) view.install(1) {
            view.write(op.value,0,0,false)
            if(view is LeafDocumentEditor)view.applyDocument()
        }
        if(view is LeafCheckedControl) view.checkedBinding.install(1) { view.checkedBinding.write(op.checked) }
        val max = 0x3fffffff
        val w = (width * density).coerceIn(0.0, max.toDouble()).roundToInt()
        val h = (height * density).coerceIn(0.0, max.toDouble()).roundToInt()
        view.measure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.AT_MOST),
                     MeasureSpec.makeMeasureSpec(h, MeasureSpec.AT_MOST))
        return doubleArrayOf(view.measuredWidth / density, view.measuredHeight / density)
    }

    private fun buildPlane(frame:Frame,replace:Boolean=false):Plan {
        val next = if(replace)linkedMapOf() else LinkedHashMap(specs)
        val created = linkedMapOf<Long, View>()
        for (op in frame.ops) when (op.tag) {
            0 -> {
                check(op.handle !in next)
                next[op.handle] = op
                created[op.handle] = create(op,frame.palette)
            }
            1 -> { val old=next.getValue(op.handle)
                if(op.fontDip!=null || old.fontDip!=null || op.weight!=null || old.weight!=null)
                    check(old.kind==op.kind) {"changing font target requires a new key"}
                if(op.fontDip!=null || old.fontDip!=null)
                    checkManualSize(created[op.handle] ?: views.getValue(op.handle))
                check(old.multiline==op.multiline) {"changing input multiline mode requires a new key"}
                check(((old.gallery?.tri ?: -1)>=0)==((op.gallery?.tri ?: -1)>=0)) {"changing tri-state mode requires a new key"}
                val questionModes=listOf(GalleryStyle.INPUT,GalleryStyle.READONLY_ANSWER)
                check(old.gallery?.role==op.gallery?.role || (old.gallery?.role in 6..7 && op.gallery?.role in 6..7) ||
                    (op.kind==4 && old.gallery?.role in questionModes && op.gallery?.role in questionModes)) {
                    "changing standard role requires a new key"
                }
                next[op.handle] = old.copy(
                enabled = op.enabled, click = op.click, label = op.label, value = op.value, hint = op.hint,
                checked=op.checked,progress=op.progress,list=op.list,row=op.row,back=op.back,navigation=op.navigation,fontDip=op.fontDip,weight=op.weight,gallery=op.gallery) }
            2 -> { check(op.handle in next); next[op.handle] = next.getValue(op.handle).copy(
                parent = op.parent, index = op.index,row=op.row) }
            3 -> { check(next.remove(op.handle) != null) }
        }
        check(next.size <= 10000 && next.values.count {it.gallery?.image!=null}<=64)
        check(next.values.filter {it.gallery?.role==GalleryStyle.MENU_TRIGGER}
            .all {it.kind==3 && it.gallery!!.actions.isNotEmpty()})
        for (op in next.values) {
            val parent = next[op.parent]
            check(op.parent == 0L || (parent != null && (parent.kind in 0..1 || parent.kind in 11..12)))
            check((op.kind==11)==(op.list!=null))
            check((op.kind==12)==(op.navigation!=null) && (!op.back || op.kind==12))
            if(op.kind==12)check(next.values.count {it.parent==op.handle}==1)
            if(parent?.kind==11) {
                val row=checkNotNull(op.row);val meta=checkNotNull(parent.list)
                check(row.list==op.parent && row.source==meta.source && row.index in 0 until meta.count)
            } else check(op.row==null)
        }
        for(group in next.values.filter {it.row!=null}.groupBy {it.parent}.values) {
            check(group.map {it.row!!.index}.toSet().size==group.size)
            check(group.map {it.row!!.key}.toSet().size==group.size)
        }
        check(frame.lists.map {it.handle}.toSet()==next.values.filter {it.kind==11}.map {it.handle}.toSet())
        check(frame.lists.map {it.handle}.toSet().size==frame.lists.size)
        for(p in frame.lists) {
            val meta=checkNotNull(next.getValue(p.handle).list)
            check(p.source==meta.source && p.finish<=meta.count && p.protected.all {it<meta.count})
        }
        check(frame.boxes.map { it.handle }.toSet() == next.keys)
        check(frame.boxes.size == next.size)
        val intents=next.values.filter {it.kind==11}.associate {op ->
            op.handle to ((views[op.handle] ?: created[op.handle]) as LeafRecyclerView).intentSerial}
        for(link in frame.fields){
            check(next[link.handle]?.kind in 4..6 &&
                (link.label==0L || next[link.label]?.gallery?.role==GalleryStyle.LABEL))
        }
        validateMessages(frame,next)
        validateVisuals(next)
        validateWorkspace(next,frame.boxes.associateBy{it.handle})
        validateNamedInputs(next,frame.fields)
        validateCalendar(next)
        validateSelect(next,frame.fields)
        validateRangeColor(next)
        for(answer in next.values.filter{it.gallery?.role==GalleryStyle.READONLY_ANSWER}){
            val question=next[answer.parent]
            check(answer.kind==4 && !answer.multiline && answer.row==null &&
                answer.id.endsWith("/k:6:answer") && question?.gallery?.role==GalleryStyle.FIELD &&
                next[question.parent]?.gallery?.role==GalleryStyle.QUESTIONNAIRE)
        }
        for(op in next.values.filter{it.gallery?.document!=null}){
            val g=checkNotNull(op.gallery)
            val parent=next[op.parent]
            check(op.kind==4 && op.multiline && op.row==null && op.id.endsWith("/k:8:document") &&
                op.click==(g.role==GalleryStyle.DOC_TEXT) && next.values.none{it.parent==op.handle})
            if(g.role==GalleryStyle.DOC_EDITOR){
                check(parent?.kind==1 && parent.id.endsWith("/k:11:editor-line") &&
                    next[parent.parent]?.gallery?.role==GalleryStyle.FIELD &&
                    next.values.count{it.parent==parent.handle && it.gallery?.role==GalleryStyle.DOC_GUTTER}==1)
            } else check(parent?.gallery?.role==GalleryStyle.FIELD)
            g.document?.validate(op.value,g.role)
        }
        val command=next.values.filter {it.gallery?.role in GalleryStyle.COMMAND..GalleryStyle.COMMAND_QUERY &&
            !(it.gallery?.role==GalleryStyle.COMMAND_RESULTS &&
                next[it.parent]?.gallery?.role in listOf(GalleryStyle.P5_SCROLL,GalleryStyle.TOOLBAR_SCROLL,
                    GalleryStyle.MESSAGE_VIEWPORT))}
        if(command.isNotEmpty()){
            check(modalOwner==null && popupOwner==null)
            val root=command.single {it.gallery?.role==GalleryStyle.COMMAND}
            val scroll=command.single {it.gallery?.role==GalleryStyle.COMMAND_SCROLL}
            val results=command.single {it.gallery?.role==GalleryStyle.COMMAND_RESULTS}
            val query=command.single {it.gallery?.role==GalleryStyle.COMMAND_QUERY}
            val field=next.getValue(query.parent)
            check(!query.multiline && field.gallery?.role==GalleryStyle.FIELD && field.parent==root.handle)
            check(scroll.parent==root.handle && results.parent==scroll.handle &&
                next.values.count {it.parent==scroll.handle}==1)
            check(command.filter {it.gallery?.role==GalleryStyle.COMMAND_ITEM}.all {it.parent==results.handle})
        }
        val disclosure=next.values.filter {it.gallery?.role in GalleryStyle.DISCLOSURE..GalleryStyle.DISCLOSURE_TRIGGER}
        if(disclosure.isNotEmpty()){
            val children=next.values.filter {next[it.parent]?.gallery?.role==GalleryStyle.DISCLOSURE}
                .groupBy {it.parent}
            for(op in disclosure) {
                if(op.gallery!!.role==GalleryStyle.DISCLOSURE_TRIGGER){
                    check(op.index==0 && !op.click && op.gallery.tri<0 &&
                        next[op.parent]?.gallery?.role==GalleryStyle.DISCLOSURE)
                } else {
                    val kids=checkNotNull(children[op.handle])
                    val trigger=kids.single {it.gallery?.role==GalleryStyle.DISCLOSURE_TRIGGER}
                    check(kids.size==(if(trigger.checked)2 else 1))
                    check(kids.all {it===trigger || it.index==1 && it.kind==0})
                }
            }
        }
        for(op in next.values.filter{it.gallery?.role in GalleryStyle.DATA_LIST..GalleryStyle.DATA_VIRTUAL}){
            check(modalOwner==null && popupOwner==null && op.label.isNotBlank() && op.row==null && !op.click)
            if(op.gallery?.role==GalleryStyle.DATA_VIRTUAL){
                check(op.list?.mode==0 && op.list.height in 24.0..256.0)
            } else check(next[op.parent]?.kind==0 && next.values.none{it.parent==op.handle})
            var parent=next[op.parent]
            while(parent!=null){
                check(parent.kind!=11 && parent.row==null &&
                    !(op.gallery?.role!=GalleryStyle.DATA_REPORT && parent.gallery?.role in
                        listOf(GalleryStyle.P5_SCROLL,GalleryStyle.TOOLBAR_SCROLL,GalleryStyle.COMMAND_SCROLL)))
                parent=next[parent.parent]
            }
        }
        validateP5Layout(next)
        val nav=next.values.filter {it.gallery?.role in GalleryStyle.STEPPER_RAIL..GalleryStyle.TAB_PANEL}
        if(nav.isNotEmpty()){
            val members=next.values.groupBy {it.parent}
            val paired=hashSetOf<Long>()
            for(op in nav){
                check(op.label.isNotBlank() && next[op.parent]?.kind==0)
                val siblings=checkNotNull(members[op.parent]).sortedBy {it.index}
                when(op.gallery!!.role){
                    GalleryStyle.TAB_STRIP->{
                        check(op.index==0 && op===siblings.first() && members[op.handle].isNullOrEmpty())
                        val selected=op.gallery.actions.singleOrNull{it.id==op.gallery.selectedTab}
                        check(siblings.size==(if(selected==null)1 else 2))
                        if(selected!=null){
                            val panel=siblings[1]
                            val key="tab-panel-"+selected.id
                            check(panel.index==1 && panel.gallery?.role==GalleryStyle.TAB_PANEL &&
                                panel.label==selected.label && panel.id.endsWith("/k:${key.toByteArray().size}:$key") &&
                                members[panel.handle]?.singleOrNull()?.index==0)
                            paired.add(panel.handle)
                        }
                    }
                    GalleryStyle.STEPPER_RAIL->{
                        check(op.index==1 && siblings.size in 4..5 && siblings[1]===op &&
                            siblings[0].gallery?.role==GalleryStyle.TITLE && siblings[0].label==op.label)
                        val steps=checkNotNull(members[op.handle]).sortedBy{it.index}
                        check(steps.size in 1..32 && steps.withIndex().all{(index,it)->
                            it.index==index && it.gallery?.role==GalleryStyle.BUTTON})
                        if(siblings.size==5)check(siblings[3].gallery?.role==GalleryStyle.ERROR)
                        val actions=siblings.last()
                        val buttons=checkNotNull(members[actions.handle]).sortedBy{it.index}
                        check(actions.kind==1 && actions.id.endsWith("/k:12:step-actions") &&
                            buttons.size==2 && buttons[0].index==0 && buttons[0].gallery?.role==GalleryStyle.BUTTON &&
                            buttons[0].id.endsWith("/k:9:step-prev") && buttons[1].index==1 &&
                            buttons[1].gallery?.role==GalleryStyle.BUTTON && buttons[1].id.endsWith("/k:9:step-next"))
                    }
                }
            }
            check(nav.filter{it.gallery?.role==GalleryStyle.TAB_PANEL}.all{it.handle in paired})
        }
        val dialogRoles=GalleryStyle.DIALOG..GalleryStyle.DIALOG_CLOSE
        if(modalOwner==null)check(next.values.none {it.gallery?.role in dialogRoles})
        check(frame.writes.map {it.handle}.toSet().size==frame.writes.size)
        check(frame.writes.all {next[it.handle]?.kind in 4..6})
        return Plan(frame,next,created,intents)
    }

    private fun stageCandidate(candidate:Candidate,replace:Boolean=false) {
        val page=buildPlane(candidate.page,replace)
        val popup=candidate.popup
        val popRoles=GalleryStyle.POPOVER..GalleryStyle.POPOVER_CLOSE
        val described=page.specs.values.filter {it.gallery?.role in popRoles}
        val selectRoots=page.specs.values.filter {it.gallery?.role==GalleryStyle.SELECT_ROOT}
        val popupPlan=if(popup==null) {
            check(described.isEmpty() && selectRoots.isEmpty());null
        } else {
            check(candidate.page.session==session && session!=0L && candidate.page.mount==eventMount)
            val root=page.specs.getValue(popup.root)
            val trigger=page.specs.getValue(popup.trigger)
            val isSelect=root.gallery?.role==GalleryStyle.SELECT_ROOT
            if(isSelect)check(selectRoots.single()==root && described.isEmpty() &&
                trigger.gallery?.role==GalleryStyle.SELECT_TRIGGER && root.gallery?.selectOpen==(popup.body!=null))
            else check(selectRoots.isEmpty() && described.size==2 && root.gallery?.role==GalleryStyle.POPOVER &&
                trigger.gallery?.role==GalleryStyle.POPOVER_TRIGGER)
            check(trigger.parent==root.handle && !trigger.click)
            val body=popup.body
            if(body==null)PopoverPlan(popup,null,null) else {
                val surface=popupPanel?.takeIf {popupRoot==popup.root && popupTrigger==popup.trigger}
                    ?: LeafView(context,runtime).also {it.popupOwner=this}
                val plan=surface.buildPlane(body,replace || surface!==popupPanel)
                val first=body.boxes.first()
                val content=plan.specs.getValue(first.handle)
                check(first.values[0]==0.0 && first.values[1]==0.0 &&
                    first.values[2] in 1.0..1_048_576.0 && first.values[3] in 1.0..1_048_576.0)
                check(content.parent==0L)
                if(isSelect)check(plan.specs.size==1 && content.gallery?.role==GalleryStyle.CHOICE_LIST &&
                    content.gallery.choices?.editable==root.gallery?.selectEditable &&
                    content.id==root.id+"/k:11:choice-list")
                else check(content.gallery?.role==GalleryStyle.POPOVER_CONTENT &&
                    plan.specs.values.none{it.gallery?.role in GalleryStyle.SELECT_ROOT..GalleryStyle.CHOICE_LIST})
                check(plan.specs.values.none {it.kind>=11 ||
                    it.gallery?.role in GalleryStyle.MENU_TRIGGER..GalleryStyle.TOOLTIP ||
                    it.gallery?.role in GalleryStyle.POPOVER..GalleryStyle.POPOVER_TRIGGER ||
                    (it.gallery?.role==GalleryStyle.POPOVER_CONTENT && it.handle!=first.handle) ||
                    (it.gallery?.role==GalleryStyle.POPOVER_CLOSE && it.click)})
                val rooted=hashSetOf(first.handle)
                fun reach(h:Long,depth:Int) {
                    check(depth<128)
                    if(h in rooted)return
                    reach(plan.specs.getValue(h).parent,depth+1)
                    rooted.add(h)
                }
                for(h in plan.specs.keys)reach(h,0)
                PopoverPlan(popup,surface,plan)
            }
        }
        val detail=candidate.modal
        val next=if(detail==null)null else {
            check(candidate.page.session==session && candidate.page.mount==eventMount)
            val handle=detail.boxes.first().handle
            val activity=context as Activity
            val window=dialog?.takeIf {it.root==handle}?.also {
                check(it.dockRight==candidate.dockRight)
            } ?: run {
                val surface=LeafView(activity,runtime)
                surface.modalOwner=this
                lateinit var fresh:LeafDialogWindow
                fresh=LeafDialogWindow(activity,surface,handle,candidate.dockRight,
                    {dialogTarget(fresh)},{target,source->dismissFact(fresh,target,source)})
                fresh
            }
            val plan=window.surface.buildPlane(detail,replace || window!==dialog)
            val root=plan.specs.getValue(handle)
            check(root.parent==0L && root.gallery?.role==GalleryStyle.DIALOG)
            check(plan.specs.values.count {it.parent==0L || it.gallery?.role==GalleryStyle.DIALOG}==1)
            check(plan.specs.values.none {it.kind>=11 || it.gallery?.role in GalleryStyle.MENU_TRIGGER..GalleryStyle.TOOLTIP})
            val close=plan.specs.values.filter {it.gallery?.role==GalleryStyle.DIALOG_CLOSE}
            check(close.size==(if(candidate.closable)1 else 0) && close.all {!it.click && it.enabled})
            val checked=hashSetOf(handle)
            fun reachesRoot(h:Long,depth:Int) {
                check(depth<128)
                if(h in checked)return
                reachesRoot(plan.specs.getValue(h).parent,depth+1)
                checked.add(h)
            }
            for(h in plan.specs.keys)reachesRoot(h,0)
            val bounds=detail.boxes.first().values
            check(bounds[0]==0.0 && bounds[1]==0.0 && bounds[2]>0.0 && bounds[3]>0.0)
            window.surface.prepared=plan
            WindowPlan(window,detail)
        }
        attemptIntents=page.intents
        prepared=page
        candidateDialog=next
        preparedPopup=popupPlan
    }

    private fun stageVisual(bytes:ByteArray) {
        check(prepared==null && candidateDialog==null && preparedPopup==null &&
            preparedVisual==null) {"Leaf visual stage overlaps pending work"}
        val (updates,revision)=parseVisual(bytes)
        stagedFocus=focusedEdit()
        rollbackDialog=null
        preparedVisual=updates
        preparedVisualRevision=revision
    }

    fun stageNative(bytes: ByteArray) {
        if(bytes.size>=4 && ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).getInt(0)==0x4a56414c){
            stageVisual(bytes)
            return
        }
        preparedVisual=null
        preparedVisualRevision=0
        val candidate=parseCandidate(bytes)
        stagedFocus=focusedEdit()
        rollbackDialog=if(dialog!=null || candidate.modal!=null || popupPanel!=null || candidate.popup!=null)
            DialogRollback(focusTicket(),dialog?.surface?.focusTicket(),popupPanel?.focusTicket(),restoreTrigger)
            else null
        stageCandidate(candidate)
    }

    private fun popoverTarget():PopoverTarget? =
        if(popupRoot==0L || !permitsFacts() || !editorsActive || activityMount==0L) null
        else PopoverTarget(popupRoot,session,eventMount,observedRevision)

    internal fun popoverBackTarget():PopoverTarget? = if(hasPopover())popoverTarget() else null

    internal fun dismissPopoverFromBack(target:PopoverTarget):Boolean =
        if(!imeVisibleForPopover())sendPopover(6,target) else false

    private fun sendPopover(cause:Int,target:PopoverTarget?=popoverTarget()):Boolean {
        if(target==null || target!=popoverTarget() || (cause!=0 && !hasPopover()))return false
        return accepted(AndroidViewsBridge.popover(runtime.owner,activityMount,target.session,target.mount,
            target.root,nextSequence(),target.revision,target.revision,cause))
    }

    private fun popupFocusables()=popupPanel?.views?.values?.filter {
        it.isEnabled && it.isShown && it.isFocusable
    }.orEmpty()

    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        if(event.action==KeyEvent.ACTION_UP && event.keyCode==selectKeyHeld){
            selectKeyHeld=0
            return true
        }
        if(event.action==KeyEvent.ACTION_DOWN && event.repeatCount>0 && event.keyCode==selectKeyHeld)return true
        if(event.action==KeyEvent.ACTION_DOWN && event.hasNoModifiers() && selectKey(event.keyCode)){
            selectKeyHeld=event.keyCode
            return true
        }
        if(event.keyCode==KeyEvent.KEYCODE_ESCAPE){
            if(imeVisibleForPopover())escapeTarget=null
            else if(event.action==KeyEvent.ACTION_DOWN && event.repeatCount==0 && hasPopover()){
                escapeTarget=popoverBackTarget()
                return true
            } else if(event.action==KeyEvent.ACTION_UP && escapeTarget!=null){
                val target=escapeTarget;escapeTarget=null
                if(!event.isCanceled)sendPopover(1,target)
                return true
            }
        }
        if(event.keyCode==KeyEvent.KEYCODE_TAB){
            if(event.action==KeyEvent.ACTION_UP && tabHeld){tabHeld=false;return true}
            if(event.action==KeyEvent.ACTION_DOWN && !imeVisibleForPopover() && hasPopover()){
                if(tabHeld)return true
                val controls=popupFocusables()
                val focused=findFocus()
                val index=controls.indexOf(focused)
                val direction=if(event.isShiftPressed)-1 else 1
                if(index>=0 || focused===views[popupTrigger] && direction>0 && controls.isNotEmpty()){
                    val next=controls.getOrNull(index+direction)
                    if(next!=null){next.isFocusableInTouchMode=true;next.requestFocus()}
                    else if(sendPopover(if(direction>0)4 else 5))tabExit=direction
                    tabHeld=true
                    return true
                }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun dispatchTouchEvent(event:MotionEvent):Boolean {
        val panel=popupPanel
        if(panel!=null && event.actionMasked==MotionEvent.ACTION_DOWN){
            val anchor=views[popupTrigger]
            fun hit(view:View):Boolean {
                val r=Rect(0,0,view.width,view.height)
                offsetDescendantRectToMyCoords(view,r)
                return event.x>=r.left && event.x<r.right && event.y>=r.top && event.y<r.bottom
            }
            // Outside sends one advisory fact but does not absorb background touch.
            if(!hit(panel) && (anchor==null || !hit(anchor)))sendPopover(2)
        }
        return super.dispatchTouchEvent(event)
    }

    private fun positionPopover(surface:LeafView,frame:PopoverFrame) {
        val bounds=checkNotNull(frame.body).boxes.first().values
        fun px(n:Double)=(n*density).roundToInt()
        surface.layoutParams=LayoutParams(
            (px(frame.x+bounds[2])-px(frame.x)).coerceAtLeast(1),
            (px(frame.y+bounds[3])-px(frame.y)).coerceAtLeast(1),Gravity.TOP or Gravity.LEFT).apply{
            leftMargin=px(frame.x);topMargin=px(frame.y)
        }
    }

    private fun applyPopover(next:PopoverPlan?,restorePopupFocus:Boolean,previousTrigger:Long,
                             previousRevision:Long) {
        val old=popupPanel
        val surface=next?.surface
        if(surface!=null){
            surface.session=session;surface.eventMount=eventMount;surface.activityMount=activityMount
            surface.editorsActive=editorsActive
            surface.prepared=checkNotNull(next.detail)
            surface.applyPlane()
            positionPopover(surface,next.frame)
            androidx.core.view.ViewCompat.setAccessibilityPaneTitle(surface,specs[next.frame.root]?.label)
            if(surface.parent!==this){
                surface.elevation=(8*density).toFloat()
                surface.isClickable=true // transparent panel margins are not the background
                addView(surface)
            }
            surface.bringToFront()
        }
        if(old!==surface){
            old?.let {removeView(it);it.clearPlane()}
            if(surface!=null){
                pauseTooltip()
                if(surface.selectList()?.editable!=true && !surface.focusCalendarCursor())surface.focusFirst()
            } else if(old!=null && restorePopupFocus){
                val anchor=views[previousTrigger]
                val moved=tabExit!=0 && anchor!=null && anchor.isShown && anchor.isEnabled &&
                    android.view.FocusFinder.getInstance().findNextFocus(this,anchor,
                        if(tabExit>0)FOCUS_FORWARD else FOCUS_BACKWARD)?.requestFocus()==true
                if(!moved && !focus(previousTrigger))focusFirst()
            }
        }
        if(old!==surface || observedRevision!=previousRevision)tabExit=0
        popupPanel=surface
        popupRoot=next?.frame?.root ?: 0L
        popupTrigger=next?.frame?.trigger ?: 0L
        preparedPopup=null
    }

    private fun dialogTarget(window:LeafDialogWindow):DialogTarget? =
        if(dialog===window && !publishing && !dialogFault && editorsActive && activityMount!=0L)
            DialogTarget(session,eventMount,observedRevision,window.root) else null

    private fun dismissFact(window:LeafDialogWindow,target:DialogTarget,source:Int) {
        if(target!=dialogTarget(window))return
        accepted(AndroidViewsBridge.overlayDismiss(runtime.owner,activityMount,target.session,target.mount,
            target.root,nextSequence(),target.revision,target.revision,source))
    }

    private fun focusTicket():Focus? {
        val view=findFocus() ?: return null
        val handle=views.entries.firstOrNull {it.value===view}?.key ?: return null
        return Focus(handle,focusedEdit())
    }

    private fun focus(handle:Long,edit:FocusedEdit?=null):Boolean {
        val v=views[handle] ?: return false
        if(!v.isShown || !v.isEnabled || !v.isFocusable || v.width==0 && v.layoutParams?.width==0)return false
        if(v is LeafEditText && edit!=null && v.binding!=edit.binding)return false
        v.isFocusableInTouchMode=true
        if(!v.requestFocus())return false
        if(v is LeafEditText && edit!=null)v.select(edit.start,edit.end)
        return true
    }

    private fun focusFirst() {
        if(specs.values.filter {it.gallery?.role!=GalleryStyle.DIALOG_CLOSE}
            .any {focus(it.handle)})return
        if(specs.values.any {focus(it.handle)})return
        isFocusableInTouchMode=true
        requestFocus()
    }

    private fun isolatePage(enabled:Boolean) {
        if(enabled && isolation==null){
            isolation=importantForAccessibility to descendantFocusability
            importantForAccessibility=IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            descendantFocusability=FOCUS_BLOCK_DESCENDANTS
        } else if(!enabled) {
            isolation?.let { (access,descendants) ->
                importantForAccessibility=access
                descendantFocusability=descendants
            }
            isolation=null
        }
    }

    private fun sizeDialog(window:LeafDialogWindow,frame:Frame) {
        val box=frame.boxes.first()
        check(box.handle==window.root)
        val size=box.values
        window.resize((size[2]*density).roundToInt().coerceAtLeast(1),
            (size[3]*density).roundToInt().coerceAtLeast(1),frame.palette[1])
    }

    private var actionMenu:LeafActionPopup?=null
    /** Lifecycle boundary (Activity pause or view detach): close this popup
     * without a business event. The owner drops its receipt separately. */
    internal fun dismissActionMenu() {
        actionMenu?.teardown();actionMenu=null
    }
    // Notification timers are host-side only: no system Toast/service, and a
    // stale generation captured by an old runnable cannot fire a new close.
    private val toastHandler=android.os.Handler(android.os.Looper.getMainLooper())
    private data class ToastRun(val generation:Long,val runnable:Runnable)
    private val toastTimers=linkedMapOf<Long,ToastRun>()
    // Last generation that fired (timeout) or was explicitly requested for this
    // handle. A frame that still shows it must not re-arm the same generation.
    private val toastFired=linkedMapOf<Long,Long>()
    private var pendingToastFocus:Pair<String,Long>?=null
    internal fun pauseToastTimers(){
        for((handle,t) in toastTimers) rememberToastFired(handle,t.generation)
        for((handle,op) in specs) {
            val live=op.gallery ?: continue
            if(live.role==GalleryStyle.TOAST_CLOSE)rememberToastFired(handle,live.toastGeneration)
        }
        cancelAllToasts();pendingToastFocus=null
    }
    private fun rememberToastFired(handle:Long,generation:Long) {
        toastFired.remove(handle)
        toastFired[handle]=generation
        while(toastFired.size>128)toastFired.remove(toastFired.keys.first())
    }
    private fun cancelToast(handle:Long){toastTimers.remove(handle)?.let{toastHandler.removeCallbacks(it.runnable)}}
    private fun cancelAllToasts(){for(t in toastTimers.values)toastHandler.removeCallbacks(t.runnable);toastTimers.clear()}
    private fun armToast(handle:Long,view:View,style:GalleryStyle) {
        val generation=style.toastGeneration
        if(toastFired[handle]==generation)return
        val current=toastTimers[handle]
        if(current!=null && current.generation==generation)return
        current?.let{toastHandler.removeCallbacks(it.runnable)}
        toastTimers.remove(handle)
        if(style.toastMilliseconds<=0)return
        val run=Runnable {
            val op=specs[handle] ?: return@Runnable
            val live=op.gallery ?: return@Runnable
            if(live.toastGeneration!=generation || live.toastMilliseconds<=0)return@Runnable
            if(views[handle]!==view || !view.isAttachedToWindow)return@Runnable
            toastTimers.remove(handle)
            rememberToastFired(handle,generation)
            if(activityMount==0L || session==0L || eventMount==0L)return@Runnable
            accepted(AndroidViewsBridge.toast(runtime.owner,activityMount,session,eventMount,handle,
                nextSequence(),observedRevision,1,generation,1))
        }
        toastTimers[handle]=ToastRun(generation,run)
        toastHandler.postDelayed(run,style.toastMilliseconds.toLong())
    }
    private fun syncToastTimers() {
        for((handle,t) in toastTimers.toList()) {
            val live=specs[handle]?.gallery
            if(live==null || live.role!=GalleryStyle.TOAST_CLOSE || live.toastGeneration!=t.generation)
                cancelToast(handle)
        }
        for((handle,op) in specs) {
            val live=op.gallery ?: continue
            if(live.role!=GalleryStyle.TOAST_CLOSE || !op.enabled)continue
            val view=views[handle] ?: continue
            armToast(handle,view,live)
        }
    }
    private fun toastFact(handle:Long,generation:Long,reason:Int) {
        if(activityMount==0L || session==0L || eventMount==0L || views[handle]==null || !permitsFacts())return
        accepted(AndroidViewsBridge.toast(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,1,generation,reason))
    }
    private var tooltip:PopupWindow?=null
    private var tooltipHandle=0L
    private var tooltipHelp=""
    private var tooltipHoverInside=false
    private var tooltipHoverSuppressed=false
    private var tooltipToken=0L
    private var nextTooltipToken=0L
    internal var tooltipVisibilityListener:(()->Unit)?=null
    internal fun hasTooltip():Boolean=tooltip?.isShowing==true
    internal fun tooltipIdentity():Long=if(tooltip?.isShowing==true)tooltipToken else 0L
    internal fun dismissTooltip(token:Long):Boolean {
        if(token==0L || token!=tooltipIdentity())return false
        closeTooltip(suppressHover=true)
        return true
    }
    internal fun dismissTooltip():Boolean {
        val was=tooltip?.isShowing==true
        closeTooltip(suppressHover=true)
        return was
    }
    internal fun pauseTooltip(){tooltipHoverInside=false;tooltipHoverSuppressed=false;closeTooltip()}
    private fun closeTooltip(suppressHover:Boolean=false) {
        val was=tooltip?.isShowing==true
        tooltip?.dismiss();tooltip=null;tooltipHandle=0;tooltipHelp="";tooltipToken=0
        if(suppressHover && tooltipHoverInside)tooltipHoverSuppressed=true
        if(was)tooltipVisibilityListener?.invoke()
    }
    private fun themeColor(attr:Int,fallback:Int):Int {
        val value=TypedValue()
        return if(context.theme.resolveAttribute(attr,value,true))value.data else fallback
    }
    private fun showTooltip(handle:Long,view:View,help:String) {
        if(hasPopover())return
        if(help.isEmpty() || !view.isAttachedToWindow)return
        if(tooltipHandle==handle && tooltip?.isShowing==true && tooltipHelp==help)return
        closeTooltip()
        val root=view.rootView
        val density=resources.displayMetrics.density
        val pad=(8*density).roundToInt()
        val textView=TextView(context).apply {
            text=help
            setPadding(pad,pad,pad,pad)
            setTextColor(themeColor(android.R.attr.textColorPrimary,android.graphics.Color.BLACK))
            setBackgroundColor(themeColor(android.R.attr.colorBackground,android.graphics.Color.WHITE))
            setTextSize(TypedValue.COMPLEX_UNIT_SP,14f)
        }
        val maxWidth=(root.width-16*density).roundToInt().coerceAtLeast(1)
        textView.measure(View.MeasureSpec.makeMeasureSpec(maxWidth,View.MeasureSpec.AT_MOST),
            View.MeasureSpec.makeMeasureSpec(0,View.MeasureSpec.UNSPECIFIED))
        val width=textView.measuredWidth.coerceAtLeast(1)
        val height=textView.measuredHeight.coerceAtLeast(1)
        val window=PopupWindow(textView,width,height,false)
        window.isOutsideTouchable=true
        window.setBackgroundDrawable(ColorDrawable(themeColor(android.R.attr.colorBackground,
            android.graphics.Color.WHITE)))
        window.elevation=4f*density
        window.setTouchInterceptor {_,event->
            if(event.action==MotionEvent.ACTION_OUTSIDE){closeTooltip();true}else false
        }
        val origin=IntArray(2)
        view.getLocationInWindow(origin)
        val gap=(4*density).toInt()
        val x=origin[0].coerceIn(0,(root.width-width).coerceAtLeast(0))
        var y=origin[1]+view.height+gap
        if(y+height>root.height)y=(origin[1]-height-gap).coerceAtLeast(0)
        window.showAtLocation(view,Gravity.TOP or Gravity.LEFT,x,y)
        tooltip=window;tooltipHandle=handle;tooltipHelp=help
        incTooltipToken()
        tooltipVisibilityListener?.invoke()
    }
    private fun incTooltipToken() {
        nextTooltipToken=if(nextTooltipToken==Long.MAX_VALUE)1L else nextTooltipToken+1
        tooltipToken=nextTooltipToken
    }
    private fun wireTooltip(view:View,op:Op) {
        val live=op.gallery ?: return
        if(live.role!=GalleryStyle.TOOLTIP)return
        val handle=op.handle
        val help=live.tooltipHelp
        view.isLongClickable=true
        view.setOnLongClickListener {
            if(views[handle]!==view)false else {
                tooltipHoverSuppressed=false
                showTooltip(handle,view,help);true
            }
        }
        view.setOnHoverListener {_,event->
            when(event.action) {
                MotionEvent.ACTION_HOVER_ENTER->{
                    tooltipHoverInside=true
                    if(!tooltipHoverSuppressed)showTooltip(handle,view,help)
                }
                MotionEvent.ACTION_HOVER_EXIT->{
                    tooltipHoverInside=false;tooltipHoverSuppressed=false
                    if(tooltipHandle==handle)closeTooltip()
                }
            }
            false
        }
        if(view is TooltipButton)view.onTooltipKey={code,event->
            if(tooltipHandle==handle && tooltip?.isShowing==true &&
                (code==KeyEvent.KEYCODE_ESCAPE || code==KeyEvent.KEYCODE_BACK)) {
                if(event.action==android.view.KeyEvent.ACTION_UP)closeTooltip(suppressHover=true)
                true
            } else false
        }
        view.onFocusChangeListener=View.OnFocusChangeListener {_,hasFocus->
            protectionFact(handle,view)
            if(hasFocus) {
                if(!tooltipHoverSuppressed)showTooltip(handle,view,help)
            } else if(tooltipHandle==handle)closeTooltip()
        }
    }
    private fun focusFallback(key:String) {
        val suffix="/k:${key.toByteArray().size}:$key"
        val target=views.values.firstOrNull {it.tag?.toString()?.endsWith(suffix)==true &&
            it.isEnabled && it.isFocusable} ?: return
        target.requestFocus()
    }
    override fun onDetachedFromWindow() {
        dismissActionMenu();pauseToastTimers();pauseTooltip()
        super.onDetachedFromWindow()
    }
    private fun applyVisualNative() {
        val updates=checkNotNull(preparedVisual)
        val revision=preparedVisualRevision
        publishing=true
        try {
            dismissActionMenu()
            for(u in updates){
                val old=specs[u.handle] ?: error("visual handle disappeared")
                val live=old.gallery ?: error("visual role disappeared")
                val gallery=live.withSample(u.sample)
                val updated=old.copy(gallery=gallery)
                specs[u.handle]=updated
                val view=views[u.handle] ?: error("visual view disappeared")
                gallery.apply(view,updated.label,palette)
                view.invalidate()
            }
            observedRevision=revision
        } finally {
            preparedVisual=null
            preparedVisualRevision=0
            publishing=false
        }
    }

    open fun applyNative() {
        if(preparedVisual!=null){applyVisualNative();return}
        val plan=candidateDialog
        val previous=dialog
        val oldPopup=popupPanel
        val restorePopupFocus=oldPopup?.selectList()?.editable!=true && (oldPopup?.findFocus()!=null || findFocus()==null)
        val previousTrigger=popupTrigger
        val previousRevision=observedRevision
        // Native callbacks are muted until both planes and the window agree.
        publishing=true
        try {
            applyPlane()
            if(plan!=null){
                val surface=plan.window.surface
                surface.session=session;surface.eventMount=eventMount;surface.activityMount=activityMount
                surface.editorsActive=editorsActive
                surface.applyPlane()
                sizeDialog(plan.window,plan.frame)
                if(previous!==plan.window){
                    if(previous==null)restoreTrigger=if(lastClick!=0L)lastClick else rollbackDialog?.page?.handle ?: 0L
                    previous?.let {it.dismiss();it.surface.clearPlane()}
                    pauseTooltip()
                    isolatePage(true)
                    dialog=plan.window
                    plan.window.publish()
                    surface.focusFirst()
                }
                plan.window.setActive(editorsActive)
            } else if(previous!=null) {
                previous.dismiss()
                previous.surface.clearPlane()
                dialog=null
                isolatePage(false)
                if(!focus(restoreTrigger))focusFirst()
                restoreTrigger=0
            }
            applyPopover(preparedPopup,restorePopupFocus,previousTrigger,previousRevision)
            lastClick=0L
            candidateDialog=null
        } catch(error:Throwable) {
            if(plan!=null && plan.window!==previous && dialog!==plan.window)plan.window.dismiss()
            throw error
        } finally {
            publishing=false
        }
        if(dialog!==previous)dialogVisibilityListener?.invoke()
        if(popupPanel!==oldPopup)popoverVisibilityListener?.invoke()
    }

    private fun validateP5Layout(next:Map<Long,Op>){
        val typed=next.values.filter{it.gallery?.role in GalleryStyle.P5_SCROLL..GalleryStyle.DIVIDER}
        if(typed.isEmpty())return
        check(modalOwner==null && popupOwner==null)
        val children=next.values.groupBy{it.parent}
        fun kids(op:Op):List<Op> = children[op.handle].orEmpty().sortedBy{it.index}.also {items->
            check(items.withIndex().all{(i,child)->child.index==i && child.row==null})
        }
        val paired=hashSetOf<Long>()
        for(op in typed){
            check(op.row==null)
            when(op.gallery!!.role){
                GalleryStyle.P5_SCROLL,GalleryStyle.TOOLBAR_SCROLL->{
                    check(op.label.isNotBlank())
                    val body=kids(op).single()
                    check(body.gallery?.role==GalleryStyle.COMMAND_RESULTS)
                    if(op.gallery.role==GalleryStyle.TOOLBAR_SCROLL){
                        val row=kids(body).single()
                        check(row.gallery?.role==GalleryStyle.TOOLBAR_ROW && row.label==op.label &&
                            row.id.endsWith("/k:15:toolbar-actions"))
                        val tools=kids(row)
                        check(tools.size==op.gallery.toolbarCount && tools.all{
                            it.gallery?.role in listOf(GalleryStyle.BUTTON,GalleryStyle.TOGGLE) && kids(it).isEmpty()
                        })
                        paired.add(row.handle)
                    }
                }
                GalleryStyle.STATUS_BAR->{
                    val cells=kids(op)
                    check(cells.size==3 && cells.zip(listOf("left","center","right")).all{(cell,key)->
                        cell.kind==2 && cell.id.endsWith("/k:${key.length}:$key") && kids(cell).isEmpty()
                    })
                    val suffix=cells.joinToString(separator=" · ",prefix=" · "){it.label}
                    check(op.label.endsWith(suffix) && op.label.removeSuffix(suffix).isNotBlank())
                }
                GalleryStyle.SPLIT->{
                    val panes=kids(op)
                    check(panes.size==3 && panes[0].kind==0 && panes[2].kind==0 &&
                        panes[0].id.endsWith("/k:10:split-left") && panes[2].id.endsWith("/k:11:split-right") &&
                        kids(panes[0]).size==1 && kids(panes[2]).size==1)
                    val divider=panes[1]
                    check(divider.gallery?.role==GalleryStyle.DIVIDER && divider.gallery.split==op.gallery.split &&
                        divider.id.endsWith("/k:10:split-grip") && divider.label.isNotBlank() && kids(divider).isEmpty())
                    paired.add(divider.handle)
                }
            }
        }
        check(typed.all{it.gallery?.role !in listOf(GalleryStyle.TOOLBAR_ROW,GalleryStyle.DIVIDER) || it.handle in paired})
    }

    private fun validateRangeColor(next:Map<Long,Op>){
        val typed=next.values.filter{it.gallery?.role in GalleryStyle.RANGE..GalleryStyle.COLOR_PREVIEW}
        if(typed.isEmpty())return
        check(modalOwner==null && popupOwner==null && typed.all{it.row==null && !it.click})
        fun Op.named(key:String)=id.endsWith("/k:${key.toByteArray().size}:$key")
        fun kids(op:Op)=next.values.filter{it.parent==op.handle}.sortedBy{it.index}
        val leader=typed.firstOrNull{it.named("p3-slider") || it.gallery?.role==GalleryStyle.COLOR_PREVIEW}
            ?: next.getValue(typed.first().parent)
        when(leader.gallery?.role){
            GalleryStyle.RANGE->check(typed.size==1 && leader.label=="缩放比例" &&
                leader.gallery.range?.high==100 && kids(leader).isEmpty())
            GalleryStyle.RADIOS->{
                val stars=kids(leader)
                check(typed.size==5 && leader.kind==1 && leader.named("p3-rating") && leader.label=="使用体验评分" && stars.size==5)
                val picked=stars.indexOfFirst{it.checked}
                for((i,star) in stars.withIndex())
                    check(star.gallery?.role==GalleryStyle.STAR && star.gallery.star==(if(i<=picked)2 else 1) &&
                        star.checked==(i==picked) && star.named("star-${i+1}") && star.label=="${i+1} 星" &&
                        kids(star).isEmpty() && star.enabled==stars.first().enabled)
            }
            GalleryStyle.COLOR_PREVIEW->{
                val field=next.getValue(leader.parent)
                val all=kids(field)
                check(typed.size==5 && leader.named("rgba-preview") && field.named("p3-color") &&
                    field.gallery?.role==GalleryStyle.FIELD && all.size in 12..13 && kids(leader).isEmpty() &&
                    all[0].gallery?.role==GalleryStyle.LABEL && all[0].label=="强调色" &&
                    all[1].gallery?.role==GalleryStyle.INPUT && all[1].named("hex-edit") &&
                    !all[1].multiline && all[2].handle==leader.handle && all.last().named("color-actions"))
                val title=leader.label
                check(title.matches(Regex("颜色预览 #[0-9A-F]{8}")))
                val result=title.substringAfter('#').chunked(2).map{it.toInt(16)}
                for((i,name) in listOf("红","绿","蓝","透明度").withIndex()){
                    val bar=all[4+2*i]
                    check(bar.named("channel-$i") && bar.label==name && kids(bar).isEmpty() &&
                        bar.gallery?.role==GalleryStyle.RANGE && bar.gallery.range?.high==255 &&
                        bar.gallery.range.accepted==result[i] && !bar.gallery.range.readOnly &&
                        all[3+2*i].label=="$name ${result[i]}")
                }
            }
            else->error("unsupported Android range/color group")
        }
        var ancestor=next[leader.parent]
        while(ancestor!=null){
            check(ancestor.kind!=11 && ancestor.row==null && ancestor.gallery?.role !in listOf(
                GalleryStyle.P5_SCROLL,GalleryStyle.COMMAND_SCROLL,GalleryStyle.MESSAGE_VIEWPORT,
                GalleryStyle.WORKSPACE,GalleryStyle.CAROUSEL))
            ancestor=next[ancestor.parent]
        }
    }

    private fun validateSelect(next:Map<Long,Op>,fields:List<FieldLink>){
        val select=next.values.filter{it.gallery?.role in GalleryStyle.SELECT_ROOT..GalleryStyle.CHOICE_LIST}
        if(select.isEmpty())return
        if(select.singleOrNull()?.gallery?.role==GalleryStyle.CHOICE_LIST){
            check(popupOwner!=null && modalOwner==null && next.size==1)
            return
        }
        check(popupOwner==null && modalOwner==null)
        val root=select.single{it.gallery?.role==GalleryStyle.SELECT_ROOT}
        fun Op.named(key:String)=id.endsWith("/k:${key.toByteArray().size}:$key")
        fun kids(op:Op)=next.values.filter{it.parent==op.handle}.sortedBy{it.index}
        val editable=checkNotNull(root.gallery).selectEditable
        val children=kids(root)
        check(root.row==null && root.label.isNotBlank() && children.size==(if(editable)3 else 1) &&
            select.size==(if(editable)3 else 2))
        val trigger=children[if(editable)1 else 0]
        check(trigger.gallery?.role==GalleryStyle.SELECT_TRIGGER && !trigger.click && trigger.row==null &&
            kids(trigger).isEmpty() && (!root.gallery.selectOpen || trigger.enabled))
        if(editable){
            val q=children.first()
            val field=next.getValue(root.parent)
            val label=kids(field).first()
            check(root.named("search-select") && field.named("p3-combo") && label.label=="常用办公地" &&
                field.gallery?.role==GalleryStyle.FIELD && label.gallery?.role==GalleryStyle.LABEL &&
                q.gallery?.role==GalleryStyle.COMBO_QUERY && q.named("query") && !q.multiline && q.row==null &&
                trigger.named("show-options") && children.last().named("clear-choice") &&
                fields.count{it.handle==q.handle && it.label==label.handle}==1)
        }else check(root.named("p3-select") && trigger.named("workspace-trigger") && trigger.label.isNotBlank())
    }

    private fun selectList()=views.values.filterIsInstance<LeafSelectList>().singleOrNull()
    private fun selectKey(key:Int):Boolean {
        val root=specs[popupRoot] ?: return false
        val style=root.gallery ?: return false
        if(style.role!=GalleryStyle.SELECT_ROOT || !permitsFacts() || !editorsActive)return false
        val focused=findFocus()
        val query=specs.values.singleOrNull{it.parent==root.handle && it.gallery?.role==GalleryStyle.COMBO_QUERY}
        val edit=query?.let{views[it.handle] as? LeafEditText}
        val popup=popupPanel?.selectList()
        if(focused!==views[popupTrigger] && (edit==null || focused!==edit) && (popup==null || focused!==popup))return false
        if(focused===edit && edit?.nativeCompositionOpen()==true)return false
        if(popup!=null){
            if(focused===edit && key==KeyEvent.KEYCODE_DPAD_CENTER)return false
            return popup.command(key)
        }
        return key==KeyEvent.KEYCODE_DPAD_DOWN && sendPopover(0)
    }

    private fun selectChoice(surface:LeafView,list:LeafSelectList,key:String):Boolean {
        if(surface!==popupPanel || surface.selectList()!==list || !list.isShown || !list.isAttachedToWindow)return false
        val target=popoverTarget() ?: return false
        if(specs[target.root]?.gallery?.role!=GalleryStyle.SELECT_ROOT)return false
        val query=specs.values.singleOrNull{it.parent==target.root && it.gallery?.role==GalleryStyle.COMBO_QUERY}
        if(query!=null){
            val edit=views[query.handle] as? LeafEditText ?: return false
            if(edit.nativeCompositionOpen() || edit.text.toString()!=query.value)return false
        }
        val bytes=try{NativeBridge.encodeUtf8(key)}catch(_:CharacterCodingException){return false}
        return accepted(AndroidViewsBridge.selectChoice(runtime.owner,activityMount,target.session,target.mount,
            target.root,nextSequence(),target.revision,bytes))
    }

    private fun describeSelect(ops:Map<Long,Op>){
        val root=ops.values.singleOrNull{it.gallery?.role==GalleryStyle.SELECT_ROOT} ?: return
        val control=ops.values.single{it.parent==root.handle && it.gallery?.role==GalleryStyle.SELECT_TRIGGER}
        val trigger=views.getValue(control.handle) as Button
        val style=checkNotNull(root.gallery)
        val dp=resources.displayMetrics.density
        val glyph=android.graphics.Path().apply{moveTo(4f,6f);lineTo(8f,10f);lineTo(12f,6f)}
        val size=kotlin.math.round(16*dp).toInt()
        val drawable=GalleryGlyph(listOf(glyph to false),trigger.currentTextColor,size)
        drawable.setBounds(0,0,size,size)
        trigger.setCompoundDrawablesRelative(null,null,drawable,null)
        trigger.contentDescription=if(style.selectEditable)"显示或隐藏选项：常用办公地" else root.label
        if(style.selectEditable)trigger.text=if(style.selectOpen)"隐藏选项" else "显示选项"
        androidx.core.view.ViewCompat.setStateDescription(trigger,if(style.selectOpen)"已展开" else "已折叠")
    }

    private fun validateCalendar(next:Map<Long,Op>){
        val parts=next.values.filter{it.gallery?.role in GalleryStyle.CALENDAR..GalleryStyle.CALENDAR_DAY}
        if(parts.isEmpty())return
        val root=parts.single{it.gallery?.role==GalleryStyle.CALENDAR}
        fun Op.named(key:String)=id.endsWith("/k:${key.toByteArray().size}:$key")
        fun kids(op:Op)=next.values.filter{it.parent==op.handle}.sortedBy{it.index}
        val embedded=root.named("date-calendar")
        check(modalOwner==null && root.row==null &&
            if(embedded)popupOwner!=null && next[root.parent]?.named("date-panel")==true &&
                next[root.parent]?.gallery?.role==GalleryStyle.POPOVER_CONTENT
            else popupOwner==null && root.named("p3-calendar"))
        val rows=kids(root)
        check(rows.size==10 && rows[0].gallery?.role==GalleryStyle.LABEL &&
            rows[0].label==(if(embedded)"截止日期" else "日历"))
        val controls=kids(rows[1])
        check(rows[1].kind==1 && controls.size==3 && controls[0].named("prev-month") &&
            controls[0].label=="上个月" && controls[0].kind==3 &&
            controls[1].gallery?.role==GalleryStyle.DESCRIPTION &&
            controls[2].named("next-month") && controls[2].label=="下个月" && controls[2].kind==3)
        val month=java.time.YearMonth.parse(controls[1].label)
        check(month.year in 1..9999 && rows[2].kind==1 && kids(rows[2]).map{it.label}==listOf("一","二","三","四","五","六","日"))
        val start=month.atDay(1).dayOfWeek.value-1
        var cursor=0
        var selected=0
        var count=0
        for(i in 0..5){
            val strip=rows[i+3]
            val cells=kids(strip)
            check(strip.kind==1 && cells.size==7)
            for((column,cell) in cells.withIndex()){
                val day=i*7+column-start+1
                check(cell.row==null && kids(cell).isEmpty())
                if(day !in 1..month.lengthOfMonth())check(cell.kind==0 && cell.gallery==null)
                else {
                    val style=checkNotNull(cell.gallery)
                    check(style.role==GalleryStyle.CALENDAR_DAY && cell.click && cell.named("day-$day"))
                    val blocked=style.calendarMark>=2
                    val picked=style.variant==3
                    check(!blocked || !cell.enabled && !picked)
                    check(picked || style.variant==4)
                    check(cell.label=="$day"+(if(picked)" ✓" else if(blocked)" ×" else ""))
                    if(style.calendarMark in listOf(1,3))cursor++
                    if(picked)selected++
                    count++
                }
            }
        }
        check(count+1==parts.size && cursor==1 && selected<=1 &&
            rows.last().kind==3 && rows.last().named("clear-date") && rows.last().label=="清除日期")
    }

    private fun activeCalendarDay(ops:Map<Long,Op>)=
        ops.values.firstOrNull{it.gallery?.role==GalleryStyle.CALENDAR_DAY && it.gallery.calendarMark==1 && it.enabled}

    private fun focusCalendarCursor()=activeCalendarDay(specs)?.let{focus(it.handle)}==true

    private fun describeCalendarDays(ops:Map<Long,Op>) {
        val root=ops.values.singleOrNull{it.gallery?.role==GalleryStyle.CALENDAR} ?: return
        val row=ops.values.single{it.parent==root.handle && it.index==1}
        val month=java.time.YearMonth.parse(ops.values.single{it.parent==row.handle && it.index==1}.label)
        for(op in ops.values)if(op.gallery?.role==GalleryStyle.CALENDAR_DAY){
            val day=op.id.substringAfterLast("/k:").substringAfter("day-").toInt()
            (views.getValue(op.handle) as LeafCalendarDay).describeDate(month.atDay(day).toString(),op.gallery.variant==3)
        }
    }

    private fun validateNamedInputs(next:Map<Long,Op>,fields:List<FieldLink>){
        val named=next.values.filter{GalleryStyle.namedEdit(it.gallery?.role)}
        if(named.isEmpty())return
        val op=named.single()
        val role=checkNotNull(op.gallery).role
        check(modalOwner==null && popupOwner==null && !op.click && !op.multiline && op.row==null &&
            next.values.none{it.parent==op.handle})
        val parent=next.getValue(op.parent)
        val field=if(role==GalleryStyle.NUMBER_EDIT)next.getValue(parent.parent) else parent
        val (id,key,label)=when(role){
            GalleryStyle.NUMBER_EDIT->Triple("p3-number","value","副本数量")
            GalleryStyle.TIME_EDIT->Triple("p3-time","time-edit","提醒时间")
            GalleryStyle.DATE_EDIT->Triple("p3-date","date-edit","截止日期")
            else->Triple("p3-otp","otp-edit","六位验证码")
        }
        fun Op.named(key:String)=this.id.endsWith("/k:${key.toByteArray().size}:$key")
        fun kids(h:Long)=next.values.filter{it.parent==h}.sortedBy{it.index}
        val children=kids(field.handle)
        val n=when(role){GalleryStyle.OTP_EDIT->4;GalleryStyle.DATE_EDIT->3;else->2}
        check(field.gallery?.role==GalleryStyle.FIELD && field.named(id) && op.named(key) && children.size in n..n+1 &&
            children[0].gallery?.role==GalleryStyle.LABEL && children[0].label==label &&
            children[1].handle==(if(role==GalleryStyle.NUMBER_EDIT)parent.handle else op.handle) &&
            (children.size==n || children.last().gallery?.role==GalleryStyle.ERROR) &&
            fields.count{it.handle==op.handle && it.label==children[0].handle}==1)
        if(role==GalleryStyle.DATE_EDIT){
            val popup=children[2]
            val trigger=kids(popup.handle).single()
            check(popup.gallery?.role==GalleryStyle.POPOVER && popup.named("date-picker-popup") &&
                trigger.gallery?.role==GalleryStyle.POPOVER_TRIGGER && trigger.named("date-trigger") &&
                op.hint=="YYYY-MM-DD")
        }
        if(role==GalleryStyle.NUMBER_EDIT){
            val row=kids(parent.handle)
            check(parent.kind==1 && row.size==3 && row[1].handle==op.handle)
            for((index,step) in listOf(0 to "decrement",2 to "increment")){
                val button=row[index]
                check(button.kind==3 && button.gallery?.role==GalleryStyle.BUTTON && button.named(step) &&
                    button.label==(if(index==0)"减少" else "增加")+label && kids(button.handle).isEmpty())
            }
        }
        if(role==GalleryStyle.OTP_EDIT){
            val cells=kids(children[2].handle)
            check(op.value.length<=6 && op.value.all{it in '0'..'9'} && children[2].kind==1 &&
                children[3].gallery?.role==GalleryStyle.DESCRIPTION && cells.size==6 &&
                children[3].label=="已输入 ${op.value.length} / 6 位")
            for((index,cell) in cells.withIndex())check(cell.kind==2 && kids(cell.handle).isEmpty() &&
                cell.label==(op.value.getOrNull(index) ?: '·').toString())
        }
        var ancestor:Op?=parent
        while(ancestor!=null){
            check(ancestor.kind!=11 && ancestor.row==null && ancestor.gallery?.role !in listOf(
                GalleryStyle.P5_SCROLL,GalleryStyle.COMMAND_SCROLL,GalleryStyle.MESSAGE_VIEWPORT,
                GalleryStyle.WORKSPACE,GalleryStyle.CAROUSEL))
            ancestor=next[ancestor.parent]
        }
    }

    private fun validateWorkspace(next:Map<Long,Op>,boxes:Map<Long,Box>){
        val parts=next.values.filter{it.gallery?.role in GalleryStyle.WORKSPACE..GalleryStyle.WORKSPACE_MENU}
        if(parts.isEmpty())return
        val root=parts.single{it.gallery?.role==GalleryStyle.WORKSPACE}
        check(modalOwner==null && popupOwner==null && root.row==null && root.id.endsWith("/k:15:workspace-board"))
        var parent=next[root.parent]
        while(parent!=null){
            check(parent.row==null && parent.kind!=11 && parent.gallery?.role !in listOf(
                GalleryStyle.CAROUSEL,GalleryStyle.P5_SCROLL,GalleryStyle.COMMAND_SCROLL,GalleryStyle.MESSAGE_VIEWPORT))
            parent=next[parent.parent]
        }
        val info=checkNotNull(root.gallery?.workspace)
        val children=next.values.filter{it.parent==root.handle}.sortedBy{it.index}
        check(parts.size==children.size+1 && parts.all{it==root || it.parent==root.handle})
        var i=0
        fun part(role:Int,key:String,id:String="",split:Int=-1):Op{
            val op=children[i++]
            val style=checkNotNull(op.gallery)
            check(op.row==null && op.label.isNotBlank() && op.id.endsWith("/k:${key.toByteArray().size}:$key") &&
                style.role==role && style.workspacePanel==id && style.workspaceSplit==split)
            val count=next.values.count{it.parent==op.handle}
            check(count==if(role==GalleryStyle.WORKSPACE_BODY)1 else 0)
            return op
        }
        for(panel in info.panels){
            val id=panel.id
            val tab=part(GalleryStyle.WORKSPACE_TAB,"tab-$id",id)
            val menu=part(GalleryStyle.WORKSPACE_MENU,"commands-$id",id)
            val stretch=if(info.grid)part(GalleryStyle.WORKSPACE_STRETCH,"stretch-$id",id) else null
            val body=part(GalleryStyle.WORKSPACE_BODY,"panel-$id",id)
            val prefix=if(!info.grid) (if(panel.visible)"当前：" else "切换：") else if(panel.locked)"锁定：" else "拖动："
            val suffix=if(!info.grid && panel.locked)"（锁定）" else ""
            check(tab.click!=info.grid && tab.enabled==(!info.disabled && (!info.grid || !panel.locked)) &&
                tab.label==prefix+body.label+suffix)
            check(menu.gallery!!.actions.isNotEmpty() && (!menu.enabled || !info.disabled && !panel.locked) &&
                menu.label==body.label+"：布局操作")
            if(stretch!=null)check(!stretch.click && stretch.enabled==(!info.disabled && !panel.locked) &&
                stretch.label=="调整跨度："+body.label)
            val box=boxes.getValue(body.handle).values
            if(!panel.visible)check(box[2]==0.0 && box[3]==0.0 && box[6]==0.0 && box[7]==0.0)
        }
        for(index in info.splits.keys)part(GalleryStyle.WORKSPACE_DIVIDER,"divider-$index",split=index)
        part(GalleryStyle.WORKSPACE_STATUS,"workspace-status")
        check(i==children.size)
    }
    private fun workspaceAllows(op:Op,all:Map<Long,Op>):Boolean {
        var p:Op?=op
        while(p!=null){
            if(p.gallery?.role==GalleryStyle.WORKSPACE_BODY){
                val id=p.gallery.workspacePanel
                return all[p.parent]?.gallery?.workspace?.panels?.any{it.id==id && it.visible}==true
            }
            p=all[p.parent]
        }
        return true
    }

    private fun validateVisuals(next:Map<Long,Op>){
        val roots=next.values.filter{it.gallery?.role==GalleryStyle.CAROUSEL}
        check(roots.size<=1)
        for(root in roots){
            check(modalOwner==null && popupOwner==null && root.kind==0 && root.row==null)
            val model=checkNotNull(root.gallery?.carousel)
            val children=next.values.filter{it.parent==root.handle}.sortedBy{it.index}
            check(children.size==(if(model.current.isEmpty())3 else 5))
            check(children[0].kind==2 && children[0].id.endsWith("/k:14:carousel-title") &&
                children[1].kind==2 && children[1].id.endsWith("/k:16:carousel-current"))
            if(model.current.isNotEmpty()){
                val key="slide-${model.current}"
                check(children[2].kind==0 && children[2].id.endsWith("/k:${key.toByteArray().size}:$key"))
            }
        }
        for(op in next.values){
            if(op.kind==13)
                check(op.gallery?.role==GalleryStyle.CHART && op.row==null && op.label.isNotBlank() &&
                    next.values.none{it.parent==op.handle})
            if(op.gallery?.role==GalleryStyle.CAROUSEL_BUTTON){
                val row=next[op.parent]
                check(row?.kind==1 && row.parent==roots.single().handle && op.kind==3 && op.click)
            }
        }
    }

    private fun validateMessages(frame:Frame,next:Map<Long,Op>){
        val viewports=next.values.filter{it.gallery?.role==GalleryStyle.MESSAGE_VIEWPORT}
        val history=next.values.filter{it.gallery?.role==GalleryStyle.MESSAGE_HISTORY}
        val receipt=frame.message
        if(receipt==null){check(viewports.isEmpty() && history.isEmpty());return}
        check(modalOwner==null && popupOwner==null)
        val view=viewports.single()
        check(view.handle==receipt.handle && view.label.isNotBlank() && view.row==null)
        val body=next.values.single{it.parent==view.handle}
        check(body.gallery?.role==GalleryStyle.COMMAND_RESULTS && body.id.endsWith("/k:7:content"))
        val rows=next.values.filter{it.parent==body.handle}
        check(rows.size in 1..256 && (rows.all{it.gallery?.role==GalleryStyle.MESSAGE} ||
            rows.size==1 && rows[0].gallery?.role==GalleryStyle.MESSAGE_TEXT))
        check(rows.mapNotNull{it.gallery?.messageId}.toSet().size==rows.size)
        val ops=next.values.single{it.parent==view.parent && it.handle!=view.handle}
        check(ops.kind==1 && ops.id.endsWith("/k:10:operations"))
        check(history.size<=1 && history.all{it.parent==ops.handle && it.id.endsWith("/k:7:history")})
    }

    private fun applyMessage(frame:Frame){
        frame.message?.let{
            val viewport=views.getValue(it.handle) as LeafMessageViewport
            viewport.active(editorsActive)
            viewport.install(it.offset,it.unread)
        }
    }

    private fun removedPanelFallback(focused:Long,next:Map<Long,Op>):Long? {
        if(focused in next)return null
        var parent=specs[focused]?.parent ?: return null
        repeat(64){
            if(parent==0L)return null
            val op=specs[parent] ?: return null
            if(op.gallery?.role==GalleryStyle.DISCLOSURE){
                next.values.firstOrNull {it.parent==parent && it.gallery?.role==GalleryStyle.DISCLOSURE_TRIGGER &&
                    !it.checked && it.enabled}?.let {return it.handle}
            } else if(op.gallery?.role==GalleryStyle.TAB_PANEL){
                next.values.firstOrNull{it.parent==op.parent && it.gallery?.role==GalleryStyle.TAB_STRIP &&
                    it.enabled}?.let {return it.handle}
            }
            parent=op.parent
        }
        return null
    }
    private fun applyPlane() {
        val focusBeforeApply=views.entries.firstOrNull {it.value.isFocused}?.key
        // Any accepted frame retires an open menu: the owner invalidates the
        // receipt at preparation, and rows/labels may no longer match.
        dismissActionMenu()
        val p = checkNotNull(prepared)
        val followCalendar=findFocus() is LeafCalendarDay
        val oldCalendarDate=if(followCalendar)
            (activeCalendarDay(specs)?.let{views[it.handle] as? LeafCalendarDay})?.dateName else null
        val panelFocus=focusBeforeApply?.let {removedPanelFallback(it,p.specs)}
        val query=p.specs.values.singleOrNull {it.gallery?.role==GalleryStyle.COMMAND_QUERY}
        val resetScroll=query!=null && specs[query.handle]?.value?.let {it!=query.value}==true
        for (op in p.frame.ops) when (op.tag) {
            0 -> views[op.handle] = p.created.getValue(op.handle)
            1 -> properties(views.getValue(op.handle), p.specs.getValue(op.handle), specs[op.handle])
            2 -> Unit
            3 -> views.remove(op.handle)?.let {
                if(specs[op.handle]?.gallery?.role==GalleryStyle.DATA_VIRTUAL)(it as LeafRecyclerView).reset()
                (it.parent as? ViewGroup)?.removeView(it)
            }
        }
        for (op in p.specs.values) {
            val view = views.getValue(op.handle)
            // Direct row roots belong to RecyclerView's physical holders.
            // Binding a holder only moves an already-built native subtree.
            if(op.row!=null)continue
            val parent = if (op.parent == 0L) this else views.getValue(op.parent) as ViewGroup
            if (view.parent !== parent) {
                (view.parent as? ViewGroup)?.removeView(view)
                parent.addView(view)
            }
        }
        // Ordering is metadata; layout is absolute DIP geometry. Avoid detaching
        // unchanged controls, which would lose focus/selection in later adapters.
        for (op in p.specs.values.sortedBy { it.index }) views.getValue(op.handle).bringToFront()
        for(op in p.specs.values){
            val edit=views[op.handle] as? LeafEditText ?: continue
            edit.visibleInWorkspace(workspaceAllows(op,p.specs))
        }
        layoutGeometry(p.frame,p.specs,p.intents)
        for ((h,op) in p.specs) {
            if(h !in p.created && op.gallery!=null && (palette!=p.frame.palette || specs[h]?.gallery!==op.gallery)){
                val view=views.getValue(h)
                op.gallery.apply(view,op.label,p.frame.palette)
                if(view is LeafDocumentReader)view.install(op.value,checkNotNull(op.gallery.document),p.frame.palette)
                if(view is LeafDocumentEditor)view.planDocument(op.value,checkNotNull(op.gallery.document),p.frame.palette)
            }
        }
        for(op in p.specs.values)if(op.gallery?.role==GalleryStyle.DOC_EDITOR){
            val peer=p.specs.values.single{it.parent==op.parent && it.gallery?.role==GalleryStyle.DOC_GUTTER}
            (views.getValue(op.handle) as LeafDocumentEditor).gutter=views.getValue(peer.handle) as LeafDocumentGutter
        }
        for(op in p.specs.values)if(p.specs[op.parent]?.gallery?.role==GalleryStyle.STATUS_BAR){
            val cell=views.getValue(op.handle) as TextView
            cell.setSingleLine()
            cell.ellipsize=android.text.TextUtils.TruncateAt.END
            cell.setTextColor(p.frame.palette[2])
        }
        val theme=p.specs.values.any {it.parent==0L && it.gallery?.role==GalleryStyle.THEME}
        if(theme && (!themedRoot || palette!=p.frame.palette))setBackgroundColor(p.frame.palette[0])
        else if(themedRoot && !theme)background=systemBackground
        themedRoot=theme;palette=p.frame.palette
        applyFields(p.frame.fields.toSet(),p.specs)
        for (write in p.frame.writes) install(write)
        if(resetScroll)p.specs.values.firstOrNull {it.gallery?.role==GalleryStyle.COMMAND_SCROLL}?.let {
            (views[it.handle] as ScrollView).scrollTo(0,0)
        }
        specs = p.specs
        observedRevision = p.frame.revision
        describeCalendarDays(specs)
        describeSelect(specs)
        if(followCalendar && oldCalendarDate!=(activeCalendarDay(specs)?.let{views[it.handle] as? LeafCalendarDay})?.dateName)
            focusCalendarCursor()
        views.values.filterIsInstance<LeafRangeBar>().forEach{it.retire()}
        applyMessage(p.frame)
        specs.values.singleOrNull{it.gallery?.role==GalleryStyle.WORKSPACE}?.let{root->
            val spec=checkNotNull(root.gallery?.workspace)
            val grips=if(spec.disabled)emptyMap() else specs.values.filter{it.parent==root.handle}.mapNotNull{op->
                val role=op.gallery?.role
                when(role){
                    GalleryStyle.WORKSPACE_DIVIDER->views.getValue(op.handle) to spec.splits.getValue(op.gallery.workspaceSplit)
                    GalleryStyle.WORKSPACE_TAB,GalleryStyle.WORKSPACE_STRETCH->
                        if(spec.panels.any{it.id==op.gallery.workspacePanel && !it.locked})views.getValue(op.handle) to 0 else null
                    else->null
                }
            }.toMap()
            (views.getValue(root.handle) as LeafWorkspace).install(grips,editorsActive)
        }
        specs.values.singleOrNull{it.gallery?.role==GalleryStyle.CAROUSEL}?.let{op->
            val name=specs.values.single{it.parent==op.handle && it.index==0}.label
            (views.getValue(op.handle) as LeafCarousel).install(name,checkNotNull(op.gallery?.carousel),editorsActive)
        }
        panelFocus?.let {handle->
            val strip=views[handle] as? LeafTabStrip
            if(strip!=null)strip.focusAccepted() else focus(handle)
        }
        syncToastTimers()
        if(tooltipHandle!=0L) {
            val live=specs[tooltipHandle]?.gallery
            if(live==null || live.role!=GalleryStyle.TOOLTIP || live.tooltipHelp!=tooltipHelp)
                closeTooltip()
        }
        for((handle,op) in specs) {
            val live=op.gallery ?: continue
            if(live.role!=GalleryStyle.TOOLTIP)continue
            val view=views[handle] ?: continue
            wireTooltip(view,op)
        }
        pendingToastFocus?.let { (key,handle) ->
            // Restore the fallback only when the accepted frame removed the
            // notified close button and nothing else took focus meanwhile.
            if(handle !in views) {
                // Restore only when this close button owned focus at apply
                // time (or nothing did). A user-moved focus is left alone.
                if(focusBeforeApply==null || focusBeforeApply==handle)focusFallback(key)
            }
            pendingToastFocus=null
        }
        prepared=null
        requestLayout()
    }
    private fun applyFields(next:Set<FieldLink>,ops:Map<Long,Op>){
        for(old in fieldLinks)if(old !in next){
            views[old.label]?.let{label->
                label.labelFor=View.NO_ID
                if(GalleryStyle.namedEdit(specs[old.handle]?.gallery?.role) || specs[old.handle]?.gallery?.role==GalleryStyle.COMBO_QUERY){
                    label.setOnClickListener(null)
                    label.isClickable=false
                }
            }
            views[old.handle]?.accessibilityDelegate=null
            (views[old.handle] as? EditText)?.error=null
        }
        for(link in next){
            val target=views.getValue(link.handle)
            if(link in fieldLinks){
                // TextView clears its error on user edits. Two different
                // rejected date drafts can leave the same accepted error link.
                if(link.invalid && ops[link.handle]?.gallery?.role==GalleryStyle.DATE_EDIT &&
                    target is EditText && target.error==null)target.error=link.help
                continue
            }
            if(target.id==View.NO_ID)target.id=View.generateViewId()
            views[link.label]?.let {label->
                label.labelFor=target.id
                if(GalleryStyle.namedEdit(ops[link.handle]?.gallery?.role) || ops[link.handle]?.gallery?.role==GalleryStyle.COMBO_QUERY)
                    label.setOnClickListener {
                        if(target.isEnabled && target.isShown && target.isAttachedToWindow)target.requestFocusFromTouch()
                    }
            }
            (target as? EditText)?.error=if(link.invalid)link.help else null
            target.accessibilityDelegate=object:View.AccessibilityDelegate(){
                override fun onInitializeAccessibilityNodeInfo(host:View,info:android.view.accessibility.AccessibilityNodeInfo){
                    super.onInitializeAccessibilityNodeInfo(host,info)
                    if(link.help.isNotEmpty() && !link.invalid)
                        info.hintText=listOfNotNull(info.hintText,link.help).joinToString(" · ")
                    info.isContentInvalid=link.invalid
                    if(link.invalid)info.error=link.help
                }
            }
        }
        fieldLinks=next
    }
    private fun layoutGeometry(frame:Frame,next:Map<Long,Op>,intents:Map<Long,Long>) {
        val boxes=frame.boxes.associateBy {it.handle}
        val protectedIndexes=frame.lists.associate {it.handle to it.protected.toSet()}
        val protectedRoots=next.values.filter {op ->
            op.row?.let {it.index in (protectedIndexes[it.list] ?: emptySet())} ?: false
        }.map {it.handle}.toSet()
        fun protectedSubtree(handle:Long):Boolean {
            var ancestor=handle
            var depth=0
            while(ancestor!=0L && depth++<64) {
                if(ancestor in protectedRoots)return true
                ancestor=next[ancestor]?.parent ?: return false
            }
            return false
        }
        val scale=density
        // Quantize global edges BEFORE subtracting the parent's origin. Rounding
        // local widths/offsets separately can put a shared seam a pixel apart.
        fun delta(edge:Double,origin:Double):Int =
            (kotlin.math.floor(edge*scale+0.5)-kotlin.math.floor(origin*scale+0.5))
                .coerceIn(-1_048_576.0,1_048_576.0).toInt()
        val holders=HashMap<Long,Rect>()
        for(box in frame.boxes) {
            val op=next.getValue(box.handle)
            val view=views.getValue(box.handle)
            val r=box.values
            val parent=boxes[op.parent]?.values
            val x=parent?.get(0) ?: 0.0
            val y=parent?.get(1) ?: 0.0
            val right=r[0]+r[2]; val bottom=r[1]+r[3]
            val l=maxOf(r[0],r[4]); val t=maxOf(r[1],r[5])
            val h=minOf(right,r[4]+r[6]); val b=minOf(bottom,r[5]+r[7])
            val clip=Rect(delta(l,r[0]),delta(t,r[1]),delta(h,r[0]),delta(b,r[1]))
            var left=delta(r[0],x); var top=delta(r[1],y)
            if(op.row!=null) {
                // The holder is the *physical hit target*, not the unconstrained
                // logical row. Preserve the root's real size and content origin
                // inside it, including when only the tail of the row is visible.
                holders[box.handle]=if(clip.isEmpty) Rect(0,-65536,1,-65535)
                    else Rect(delta(l,x),delta(t,y),delta(h,x),delta(b,y))
                left=if(clip.isEmpty) 0 else -clip.left
                top=if(clip.isEmpty) 0 else -clip.top
            }
            view.layoutParams=LayoutParams(delta(right,r[0]),delta(bottom,r[1]),Gravity.TOP or Gravity.LEFT).apply {
                leftMargin=left; topMargin=top
            }
            if(clip.isEmpty)clip.setEmpty()
            view.clipBounds=clip
            // Keep retained editors visible even with an empty paint/hit area.
            view.visibility=if(!clip.isEmpty || protectedSubtree(box.handle)) VISIBLE else INVISIBLE
        }
        for(p in frame.lists) {
            val meta=checkNotNull(next.getValue(p.handle).list)
            val list=views.getValue(p.handle) as LeafRecyclerView
            val rows=next.values.filter {it.row?.list==p.handle}.sortedBy {it.row!!.index}.map {op ->
                LeafRecyclerView.Row(op.handle,op.row!!.index,views.getValue(op.handle),holders.getValue(op.handle),
                    op.row.index in p.protected)
            }
            list.install(p.source,meta.count,p.offset,p.total,p.height,rows,intents[p.handle] ?: list.intentSerial)
        }
    }
    fun discardNative() {
        prepared=null
        preparedVisual=null
        preparedVisualRevision=0
        candidateDialog?.window?.surface?.prepared=null
        candidateDialog=null
        preparedPopup=null
    }
    fun replayNative(bytes: ByteArray) {
        val rollback=rollbackDialog
        val magic=if(bytes.size>=4)ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).int else 0
        check(magic!=0x4a56414c) {"visual increment cannot be replayed"}
        if(rollback!=null || dialog!=null || popupPanel!=null || magic==0x4d44414c || magic==0x4f50414c){
            try {
                val priorTrigger=rollback?.trigger ?: restoreTrigger
                val candidate=parseCandidate(bytes)
                stageCandidate(candidate,replace=true)
                val pagePlan=prepared
                val modalPlan=candidateDialog?.window?.surface?.prepared
                clearPlane()
                prepared=pagePlan
                candidateDialog?.window?.surface?.let {it.clearPlane();it.prepared=modalPlan}
                preparedPopup?.surface?.clearPlane()
                applyNative()
                rollback?.let {
                    if(dialog!=null) {
                        restoreTrigger=priorTrigger
                        val focus=it.modal
                        if(focus==null || !dialog!!.surface.focus(focus.handle,focus.edit))
                            dialog!!.surface.focusFirst()
                    } else if(it.popup!=null && popupPanel!=null) {
                        if(!popupPanel!!.focus(it.popup.handle,it.popup.edit))popupPanel!!.focusFirst()
                    } else {
                        val focus=it.page
                        if(focus!=null)focus(focus.handle,focus.edit)
                    }
                }
            } catch(error:Throwable) {
                dialogFault=true
                disposeNative()
                throw error
            }
            return
        }
        // If the edit still exists but no longer owns focus, the user has
        // moved elsewhere. Recover its pre-apply snapshot only if it was
        // removed by the failed mutation and no other View now has focus.
        val focus=focusedEdit() ?: stagedFocus?.takeIf {findFocus()==null && it.handle !in views}
        disposeNative()
        stageNative(bytes)
        applyNative()
        if(focus!=null){
            val editor=views[focus.handle] as? LeafEditText
            if(editor!=null && editor.binding==focus.binding && editor.isEnabled && editor.requestFocus())
                editor.select(focus.start,focus.end)
        }
    }
    fun geometryNative(bytes:ByteArray) {
        val candidate=parseCandidate(bytes)
        val window=dialog
        check((candidate.modal==null)==(window==null))
        try {
            if(window!=null) {
                val detail=checkNotNull(candidate.modal)
                check(window.dockRight==candidate.dockRight)
                window.surface.geometryPlane(detail)
                sizeDialog(window,detail)
            }
            geometryPlane(candidate.page)
            val popup=candidate.popup
            check((popup?.root ?: 0L)==popupRoot && (popup?.trigger ?: 0L)==popupTrigger)
            check((popup?.body==null)==(popupPanel==null))
            popupPanel?.let {
                val body=checkNotNull(popup?.body)
                it.geometryPlane(body)
                positionPopover(it,popup)
            }
        } catch(error:Throwable) {
            if(window!=null || popupPanel!=null){dialogFault=true;disposeNative()}
            throw error
        }
    }
    private fun geometryPlane(f:Frame) {
        check(f.ops.isEmpty() && f.writes.isEmpty())
        check(f.session==session && f.mount==eventMount && f.revision==observedRevision)
        check(f.boxes.map {it.handle}.toSet()==specs.keys && f.boxes.size==specs.size)
        layoutGeometry(f,specs,attemptIntents)
        applyMessage(f)
        requestLayout()
    }
    fun bindNative(bytes: ByteArray) {
        val f = parse(bytes)
        session = f.session; eventMount = f.mount; sequence = 0
        dialog?.let {
            it.resetBack()
            it.surface.session=session;it.surface.eventMount=eventMount
            it.setActive(editorsActive)
        }
        popupPanel?.let {it.session=session;it.eventMount=eventMount}
        escapeTarget=null;tabHeld=false;tabExit=0
        protection.clear()
    }
    private fun protectionFact(handle:Long,view:View) {
        if(!editorsActive || activityMount==0L || views[handle]!==view)return
        // Only typed row descendants participate. Nim validates the complete
        // accepted ancestor identities, including every enclosing list.
        var ancestor=handle
        var inRow=false
        var depth=0
        while(ancestor!=0L && depth++<64) {
            val op=specs[ancestor] ?: return
            if(op.row!=null) {inRow=true;break}
            ancestor=op.parent
        }
        if(!inRow)return
        val binding=when(view) {
            is LeafEditText -> view.binding
            is LeafCheckedControl -> view.checkedBinding.generation
            else -> 1L
        }
        val reasons=if(view is LeafEditText)view.protectionReasons() else if(view.isFocused)1 else 0
        val fact=Protection(binding,reasons)
        if(protection[handle]==fact || (protection[handle]==null && reasons==0))return
        if(accepted(AndroidViewsBridge.protect(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,binding,reasons)))protection[handle]=fact
    }
    /** JNI samples actual focus/spans before safeTurn can consume queued row
     * requests. Paused and stale Activity calls cannot update the receipt. */
    fun collectProtectionNative(mount:Long) {
        if(!editorsActive || mount!=activityMount)return
        protection.keys.retainAll(views.keys)
        for((handle,view) in views)protectionFact(handle,view)
    }
    private fun structuredFact(handle:Long,view:LeafEditText,code:Int):Boolean {
        val op=specs[handle] ?: return false
        if(views[handle]!==view || !editorsActive || !permitsFacts() || activityMount==0L ||
            !view.isEnabled || !view.isFocused || !view.isShown || view.readOnlyAnswer ||
            (op.gallery?.role !in GalleryStyle.NUMBER_EDIT..GalleryStyle.TIME_EDIT &&
                op.gallery?.role!=GalleryStyle.DATE_EDIT) || view.text.toString()!=op.value)
            return false
        return accepted(AndroidViewsBridge.structuredSubmit(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,view.binding,code))
    }

    private fun inputFact(handle: Long, view: LeafEditText, kind: Int, phase: Int): Boolean {
        if (views[handle] !== view || activityMount == 0L || !permitsFacts()) return false
        protectionFact(handle,view)
        if(view is LeafDocumentEditor){
            if(kind!=1 && kind!=3 || view.readOnlyAnswer || !view.isEnabled || !editorsActive)return false
            val fact=view.logicalFact() ?: return false
            val bytes=try{NativeBridge.encodeUtf8(fact.value)}catch(_:CharacterCodingException){return false}
            if(bytes.size>128*1024)return false
            val admitted=accepted(AndroidViewsBridge.documentEdit(runtime.owner,activityMount,session,eventMount,handle,
                nextSequence(),observedRevision,view.binding,bytes,phase,kind==3,fact.anchor,fact.caret))
            if(admitted)view.remember(fact)
            return admitted
        }
        val text = view.text.toString()
        val command=specs[handle]?.takeIf {it.gallery?.role==GalleryStyle.COMMAND_QUERY}
        if(command!=null && kind==2){
            if(!editorsActive || phase!=0 || text!=command.value)return false
            return accepted(AndroidViewsBridge.commandSubmit(runtime.owner,activityMount,session,eventMount,
                handle,nextSequence(),observedRevision,view.binding))
        }
        if (text.length > 1048576) return false
        val bytes = try { NativeBridge.encodeUtf8(text) } catch (_: CharacterCodingException) { return false }
        if (bytes.size > 1048576) return false
        return accepted(AndroidViewsBridge.input(runtime.owner, activityMount, session, eventMount, handle,
            nextSequence(), observedRevision, view.binding, kind, bytes, phase,
            view.selectionStart.coerceAtLeast(0), view.selectionEnd.coerceAtLeast(0)))
    }
    /** The owner validated the trigger and asked for the transient list. The
     * popup only reports a chosen id; the owner revalidates the receipt. */
    fun menuNative(bytes:ByteArray) {
        if(!permitsFacts())return
        val frame=parse(bytes)
        check(frame.ops.size==1 && frame.boxes.isEmpty() && frame.writes.isEmpty())
        val handle=frame.ops.single().handle
        // The owner confirms one per-open generation in the private command's
        // session field. Never reuse the newest value when an old list reports.
        val generation=frame.session
        if(generation==0L)return
        val view=views[handle] ?: return
        val actions=specs[handle]?.gallery?.actions ?: return
        if(!view.isAttachedToWindow || !view.isShown)return
        val boundSession=session
        val boundMount=eventMount
        val boundRevision=observedRevision
        if(boundSession==0L || boundMount==0L)return
        actionMenu?.teardown()
        actionMenu=LeafActionPopup.open(view,actions) { id ->
            actionFact(boundSession,boundMount,boundRevision,generation,handle,id)
        }
    }
    private fun menuFact(handle:Long) {
        val op=specs[handle] ?: return
        if(op.gallery?.role !in listOf(GalleryStyle.MENU_TRIGGER,GalleryStyle.WORKSPACE_MENU) || !op.enabled || activityMount==0L ||
            session==0L || eventMount==0L)return
        accepted(AndroidViewsBridge.menu(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,1))
    }
    private fun actionFact(sessionId:Long,mount:Long,revision:Long,generation:Long,
        handle:Long,id:String) {
        if(activityMount==0L || views[handle]==null || !permitsFacts())return
        val bytes=try {NativeBridge.encodeUtf8(id)} catch(_:CharacterCodingException) {return}
        if(bytes.isEmpty() || bytes.size>128)return
        accepted(AndroidViewsBridge.action(runtime.owner,activityMount,sessionId,mount,handle,
            nextSequence(),revision,1,generation,bytes))
    }
    private fun calendarFact(handle:Long,day:LeafCalendarDay,code:Int):Boolean {
        if(views[handle]!==day || !editorsActive || !permitsFacts() || activityMount==0L ||
            !day.isShown || !day.isEnabled || !day.hasWindowFocus())return false
        return accepted(AndroidViewsBridge.calendarKey(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,code))
    }
    private fun rangeFact(handle:Long,view:LeafRangeBar,value:Int):Boolean {
        if(views[handle]!==view || !editorsActive || !permitsFacts() || activityMount==0L ||
            !view.isAttachedToWindow || !view.isShown || !view.isEnabled || !view.hasWindowFocus())return false
        return accepted(AndroidViewsBridge.galleryRange(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,value))
    }
    private fun checkedFact(handle:Long,view:CompoundButton,binding:Long,value:Boolean):Boolean {
        if(views[handle]!==view || activityMount==0L || !permitsFacts() ||
            (view is LeafDisclosureButton || view is LeafRatingStar) && !editorsActive)return false
        return accepted(AndroidViewsBridge.checked(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,binding,value))
    }
    private fun workspaceFact(root:Long,origin:View,action:Int,x:Double,y:Double):Boolean {
        val view=views[root] as? LeafWorkspace ?: return false
        if(!editorsActive || !permitsFacts() || activityMount==0L || !view.hasWindowFocus() ||
            !origin.isAttachedToWindow || !origin.isShown || !origin.isEnabled || origin.parent!==view)return false
        val source=views.entries.firstOrNull{it.value===origin}?.key ?: return false
        return accepted(AndroidViewsBridge.workspace(runtime.owner,activityMount,session,eventMount,root,source,
            nextSequence(),observedRevision,action,x,y))
    }
    private fun carouselFact(handle:Long,view:LeafCarousel,origin:View?,action:Int):Boolean{
        if(!editorsActive || activityMount==0L || views[handle]!==view || !permitsFacts() ||
            !view.isAttachedToWindow || !view.isShown || !view.hasWindowFocus())return false
        val source=if(origin==null)0L else views.entries.firstOrNull{it.value===origin}?.key ?: return false
        return accepted(AndroidViewsBridge.carousel(runtime.owner,activityMount,session,eventMount,handle,source,
            nextSequence(),observedRevision,observedRevision,action))
    }
    private fun documentLinkFact(handle:Long,view:LeafDocumentReader,range:LeafDocRange):Boolean {
        val op=specs[handle] ?: return false
        if(views[handle]!==view || !editorsActive || activityMount==0L || !permitsFacts() ||
            op.gallery?.role!=GalleryStyle.DOC_TEXT || !op.enabled || !op.click || op.value!=view.displayedText)return false
        return accepted(AndroidViewsBridge.documentLink(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,observedRevision,range.first,range.last))
    }
    private fun messageReady(handle:Long,view:LeafMessageViewport):Boolean=
        views[handle]===view && editorsActive && activityMount!=0L && permitsFacts() && view.isShown
    private fun messageScrollFact(handle:Long,view:LeafMessageViewport,offset:Double):Int{
        if(!messageReady(handle,view))return -1
        return acceptedCount(AndroidViewsBridge.messageScroll(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,observedRevision,offset))
    }
    private fun messageUnreadFact(handle:Long,view:LeafMessageViewport,count:Int):Boolean{
        if(!messageReady(handle,view))return false
        return accepted(AndroidViewsBridge.messageUnread(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,observedRevision,count))
    }
    private fun scrollFact(handle:Long,view:LeafRecyclerView,offset:Double):Boolean {
        if(views[handle]!==view || activityMount==0L || !permitsFacts())return false
        val source=specs[handle]?.list?.source ?: return false
        return accepted(AndroidViewsBridge.scroll(runtime.owner,activityMount,session,eventMount,handle,
            nextSequence(),observedRevision,source,offset))
    }
    private fun install(write: Write) {
        val view = views.getValue(write.handle)
        if(view is LeafCheckedControl) {
            view.checkedBinding.install(write.binding) {
                for(effect in write.effects) {
                    check(effect.kind==2) { "Unsupported Android checked effect" }
                    if(view is LeafTriCheck)view.writeState(effect.checked-2)
                    else {check(effect.checked in 0..1);view.checkedBinding.write(effect.checked==1)}
                }
            }
            view.checkedBinding.active(editorsActive)
        } else {
            check(view is LeafEditText)
            view.install(write.binding) {
            for (effect in write.effects) when (effect.kind) {
                0 -> view.cancelComposition()
                1 -> view.write(effect.value, effect.anchor, effect.caret, effect.force)
                3 -> view.select(effect.anchor, effect.caret)
                else -> error("Unsupported Android input effect")
            }
            if(view is LeafDocumentEditor)view.applyDocument()
            }
            view.active(editorsActive)
        }
    }
    open fun editNative(bytes: ByteArray) {
        val f = parse(bytes)
        check(f.ops.isEmpty() && f.boxes.isEmpty())
        f.writes.forEach { write ->
            val surface=dialog?.surface ?: popupPanel
            if(surface!=null && write.handle in surface.views)surface.install(write) else install(write)
        }
    }
    fun selectionNative(bytes: ByteArray): DoubleArray {
        val handle=parse(bytes).ops.single().handle
        val view=(views[handle] ?: (dialog?.surface ?: popupPanel)?.views?.getValue(handle)) as LeafEditText
        if(view is LeafDocumentEditor)view.logicalFact()?.let{
            return doubleArrayOf(it.anchor.toDouble(),it.caret.toDouble())
        }
        return doubleArrayOf(view.selectionStart.coerceAtLeast(0).toDouble(),
            view.selectionEnd.coerceAtLeast(0).toDouble())
    }
    fun editorsActiveNative(value: Boolean) {
        editorsActive = value
        dialog?.let {it.surface.editorsActiveNative(value);it.setActive(value)}
        popupPanel?.editorsActiveNative(value)
        if(!value){
            escapeTarget=null;tabHeld=false;tabExit=0
            views.values.filterIsInstance<LeafDivider>().forEach {it.cancelDrag()}
            views.values.filterIsInstance<LeafDataList>().forEach {it.cancelIntent()}
        }
        views.values.filterIsInstance<LeafMessageViewport>().forEach {it.active(value)}
        views.values.filterIsInstance<LeafCarousel>().forEach {it.foreground(value)}
        views.values.filterIsInstance<LeafWorkspace>().forEach {it.foreground(value)}
        if(!value)views.values.filterIsInstance<LeafRangeBar>().forEach{it.retire()}
        views.values.filterIsInstance<LeafEditText>().forEach { it.active(value) }
        views.values.filterIsInstance<LeafCheckedControl>().forEach { it.checkedBinding.active(value) }
    }
    internal fun closeDialogWindow() {
        dialog?.let {it.dismiss();it.surface.clearPlane()}
        dialog=null
        isolatePage(false)
    }
    open fun disposeNative() {
        discardNative()
        closeDialogWindow()
        popupPanel?.let {removeView(it);it.clearPlane()}
        popupPanel=null;popupRoot=0L;popupTrigger=0L
        escapeTarget=null;tabHeld=false;tabExit=0
        rollbackDialog=null
        restoreTrigger=0L
        lastClick=0L
        clearPlane()
    }
    private fun clearPlane() {
        dismissActionMenu();pauseToastTimers();pauseTooltip()
        stagedFocus=null;fieldLinks=emptySet();palette=emptyList();if(themedRoot)background=systemBackground;themedRoot=false
        views.values.filterIsInstance<LeafRecyclerView>().forEach {it.reset()}
        removeAllViews()
        views.clear(); specs.clear(); prepared = null
        preparedVisual=null;preparedVisualRevision=0
        protection.clear()
        attemptIntents=emptyMap()
    }
}
