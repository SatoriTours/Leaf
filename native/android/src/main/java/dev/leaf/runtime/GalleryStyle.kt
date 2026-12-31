package dev.leaf.runtime

import android.content.res.ColorStateList
import android.graphics.*
import android.graphics.drawable.*
import android.view.Gravity
import android.view.View
import android.widget.*
import kotlin.math.roundToInt

/** Bounded data from shared iconPrimitives and local galleryImageSource.
 * Decode on stage (also for detached measurement), never from a path/URL. */
internal class GalleryStyle(val role:Int,val variant:Int,val size:Int,val invalid:Boolean,
    val loading:Boolean,val tri:Int,val paths:List<Pair<Path,Boolean>>,val initials:String,val image:Bitmap?,val sample:Int,
    val actions:List<ActionCommand>,val toastGeneration:Long,val toastMilliseconds:Int,
    val toastFallback:String,val tooltipHelp:String,val selectedTab:String,val toolbarCount:Int,val split:LeafSplit?,val data:LeafData?,val messageId:String,val history:Long,val document:LeafDocSpec?,val carousel:LeafCarouselSpec?,val carouselCommand:LeafCarouselCommand?,val chart:LeafChartFrame?,val workspace:LeafWorkspaceSpec?,val workspacePanel:String,val workspaceSplit:Int,val timeReadOnly:Boolean,val range:LeafRange?,val star:Int,val rgba:IntArray?,val calendarMark:Int,val selectEditable:Boolean,val selectOpen:Boolean,val choices:LeafSelectModel?) {
    companion object {
        const val THEME=1; const val TITLE=2; const val BUTTON=3; const val INPUT=4
        const val FIELD=5; const val DESCRIPTION=6; const val ERROR=7; const val LABEL=8
        const val CHECK=9; const val SWITCH=10; const val AVATAR=11; const val ICON=12
        const val TEXTAREA=13; const val RADIOS=14; const val RADIO=15; const val TOGGLE=16
        const val BADGE=17; const val TAG=18; const val KBD=19; const val KEYS=20
        const val ALERT=21; const val ALERT_TITLE=22; const val ALERT_BODY=23; const val GROUP=24
        const val PROGRESS=25; const val SKELETON=26; const val SPINNER=27; const val RAIL=28; const val IMAGE=29
        const val MENU_TRIGGER=30
        const val TOAST_CLOSE=31
        const val TOOLTIP=32
        const val DIALOG=33;const val DIALOG_HEADER=34;const val DIALOG_TITLE=35
        const val DIALOG_DESCRIPTION=36;const val DIALOG_CONTENT=37
        const val DIALOG_FOOTER=38;const val DIALOG_CLOSE=39
        const val POPOVER=40;const val POPOVER_TRIGGER=41;const val POPOVER_CONTENT=42;const val POPOVER_CLOSE=43
        const val COMMAND=44;const val COMMAND_ITEM=45;const val COMMAND_SCROLL=46
        const val COMMAND_RESULTS=47;const val COMMAND_QUERY=48
        const val DISCLOSURE=49;const val DISCLOSURE_TRIGGER=50
        const val STEPPER_RAIL=51;const val TAB_STRIP=52;const val TAB_PANEL=53
        const val P5_SCROLL=54;const val TOOLBAR_SCROLL=55;const val TOOLBAR_ROW=56
        const val STATUS_BAR=57;const val SPLIT=58;const val DIVIDER=59
        const val DATA_LIST=60;const val DATA_REPORT=61;const val DATA_TREE=62;const val DATA_VIRTUAL=63
        const val BUBBLE=64;const val MESSAGE=65;const val QUESTIONNAIRE=66;const val READONLY_ANSWER=67
        const val MESSAGE_TEXT=68;const val MESSAGE_CAPTION=69;const val MESSAGE_VIEWPORT=70;const val MESSAGE_HISTORY=71
        const val DOC_TEXT=72;const val DOC_DIFF=73;const val DOC_EDITOR=74;const val DOC_GUTTER=75
        const val CAROUSEL=76;const val CAROUSEL_BUTTON=77;const val CHART=78
        const val WORKSPACE=79;const val WORKSPACE_BODY=80;const val WORKSPACE_TAB=81
        const val WORKSPACE_STRETCH=82;const val WORKSPACE_DIVIDER=83;const val WORKSPACE_STATUS=84;const val WORKSPACE_MENU=85
        const val NUMBER_EDIT=86;const val TIME_EDIT=87;const val OTP_EDIT=88
        const val RANGE=89;const val STAR=91;const val COLOR_PREVIEW=92
        const val CALENDAR=93;const val CALENDAR_DAY=94;const val DATE_EDIT=95
        fun namedEdit(role:Int?)=role in NUMBER_EDIT..OTP_EDIT || role==DATE_EDIT
        const val SELECT_ROOT=96;const val SELECT_TRIGGER=97;const val COMBO_QUERY=98;const val CHOICE_LIST=99
        fun read(kind:Int,p2:Boolean,actions:Boolean,int:()->Int,num:()->Double,long:()->Long,
            str:()->String,blob:()->ByteArray):GalleryStyle? {
            val role=int()
            if(role==0)return null
            require(role in THEME..(if(actions)CHOICE_LIST else if(p2)IMAGE else ICON) && kind==when(role){
                THEME,FIELD,ALERT,GROUP,DIALOG,DIALOG_CONTENT,POPOVER,POPOVER_CONTENT,COMMAND,COMMAND_SCROLL,COMMAND_RESULTS,DISCLOSURE,STEPPER_RAIL,TAB_PANEL,P5_SCROLL,TOOLBAR_SCROLL,BUBBLE,QUESTIONNAIRE,MESSAGE_VIEWPORT,CAROUSEL,WORKSPACE,WORKSPACE_BODY,CALENDAR,SELECT_ROOT,CHOICE_LIST->0; RADIOS->if(kind==1)1 else 0; KEYS,DIALOG_HEADER,DIALOG_FOOTER,TOOLBAR_ROW,STATUS_BAR,SPLIT,MESSAGE->1
                BUTTON,MENU_TRIGGER,TOAST_CLOSE,TOOLTIP,DIALOG_CLOSE,POPOVER_TRIGGER,POPOVER_CLOSE,COMMAND_ITEM,MESSAGE_HISTORY,CAROUSEL_BUTTON,WORKSPACE_TAB,WORKSPACE_STRETCH,WORKSPACE_MENU,CALENDAR_DAY,SELECT_TRIGGER->3; INPUT,TEXTAREA,COMMAND_QUERY,READONLY_ANSWER,DOC_TEXT,DOC_DIFF,DOC_EDITOR,NUMBER_EDIT,TIME_EDIT,OTP_EDIT,DATE_EDIT,COMBO_QUERY->4; CHECK,RADIO,TOGGLE,DISCLOSURE_TRIGGER,STAR->5; SWITCH->6; PROGRESS->7
                BADGE,TAG,KBD,SKELETON,SPINNER,RAIL,TAB_STRIP,DIVIDER,RANGE,WORKSPACE_DIVIDER,DATA_LIST,DATA_REPORT,DATA_TREE->8; DATA_VIRTUAL->11; CHART->13; else->2
            })
            val variant=int().also {require(it in 0..5)}
            val size=int().also {require(it in 0..7)}
            fun flag()=int().also {require(it in 0..1)}!=0
            val invalid=flag();val loading=flag()
            val tri=int().also {require(it in 0..3 && (it==0 || role==CHECK))}-1
            fun coord()=num().also {require(it in -16.0..32.0)}.toFloat()
            val paths=List(int().also {require(it in 0..64)}) {
                val primitive=int();val filled=flag();val path=Path()
                when(primitive){
                    0,1->{
                        val n=int().also {require(it in 2..128)}
                        path.moveTo(coord(),coord())
                        repeat(n-1){path.lineTo(coord(),coord())}
                        if(primitive==1)path.close()
                    }
                    2->path.addCircle(coord(),coord(),coord(),Path.Direction.CW)
                    3->{val x=coord();val y=coord();val w=coord();val h=coord();val r=coord()
                        path.addRoundRect(x,y,x+w,y+h,r,r,Path.Direction.CW)}
                    else->error("Invalid gallery icon primitive")
                }
                path to filled
            }
            val initials=if(role==AVATAR)str() else ""
            val sample=when(role){
                SKELETON->int().also {require(it in 500..1000)}
                SPINNER,RAIL->int().also {require(it in 0..360)}
                IMAGE->int().also {require(it in 0..1)}
                else->0
            }
            val image=if(role==AVATAR || role==IMAGE)decode(blob()) else null
            // ABI15/16 menu trigger: stable ids, visible labels, disabled flags.
            // Shared actionReason keeps its UTF-8/whitespace bounds in the wire;
            // this reader only rejects structurally unusable rows.
            val toastGeneration=if(role==TOAST_CLOSE)long().also {require(it>0)} else 0L
            val toastMilliseconds=if(role==TOAST_CLOSE)int().also {
                require(it==0 || it in 250..60000)
            } else 0
            val toastFallback=if(role==TOAST_CLOSE)str().also {
                require(it.isNotEmpty() && it.length<=128 && '\u0000' !in it)
            } else ""
            val tooltipHelp=if(role==TOOLTIP)str().also {
                require(it.isNotEmpty() && it.length<=2048 && '\u0000' !in it)
            } else ""
            val commands=if(role==MENU_TRIGGER || role==WORKSPACE_MENU || role==TAB_STRIP) {
                val count=int().also {require(it in 1..(if(role==TAB_STRIP)32 else 64))}
                val parsed=List(count) {ActionCommand(str(),str(),int().also {flag->
                    require(flag in 0..1)
                }==1)}
                require(parsed.all {it.id.isNotEmpty() && it.label.isNotEmpty()})
                require(parsed.map {it.id}.toSet().size==parsed.size)
                parsed
            } else emptyList()
            val selected=if(role==TAB_STRIP)str().also {id->
                require(id.isEmpty() || commands.any{it.id==id && !it.disabled})
            } else ""
            val toolCount=if(role==TOOLBAR_SCROLL)int().also{require(it in 1..32)} else 0
            val split=if(role==SPLIT || role==DIVIDER)LeafSplit(int(),int(),int(),int(),int()).also {
                require(it.min in 1..998 && it.max in (it.min+1)..999 && it.ratio in it.min..it.max &&
                    it.leftMin in 0..4096 && it.rightMin in 0..4096)
            } else null
            val data=when(role){
                DATA_LIST,DATA_REPORT->LeafData.read(role==DATA_REPORT,int,str)
                DATA_TREE->LeafData.readTree(int,str)
                else->null
            }
            val messageId=if(role==MESSAGE)str().also {
                require(it.isNotBlank() && it.toByteArray(Charsets.UTF_8).size<=128 && '\u0000' !in it)
            } else ""
            val history=if(role==MESSAGE_HISTORY)long() else 0L
            val document=if(role in DOC_TEXT..DOC_EDITOR)LeafDocSpec.read(int,str) else null
            val carousel=if(role==CAROUSEL)LeafCarouselSpec.read(int,str) else null
            val carouselButton=if(role==CAROUSEL_BUTTON)LeafCarouselCommand(int(),str()).also{
                require(it.code in LeafCarouselCommand.PREVIOUS..LeafCarouselCommand.PAUSE &&
                    (it.code==LeafCarouselCommand.CHOOSE)==it.target.isNotEmpty())
                require(it.target.toByteArray(Charsets.UTF_8).size<=128)
            } else null
            val chart=if(role==CHART)LeafChartFrame.read(int,num,str) else null
            val workspace=if(role==WORKSPACE)LeafWorkspaceSpec.read(int,str) else null
            val workspacePanel=if(role in WORKSPACE_BODY..WORKSPACE_STRETCH || role==WORKSPACE_MENU)
                LeafWorkspaceSpec.id(str) else ""
            val workspaceSplit=if(role==WORKSPACE_DIVIDER)int().also{require(it in 0..14)} else -1
            val timeReadOnly=role==TIME_EDIT && flag()
            val range=if(role==RANGE)LeafRange.read(int) else null
            val star=if(role==STAR)int().also{require(it in 1..2)} else 0
            val rgba=if(role==COLOR_PREVIEW)IntArray(64){int().also{require(it ushr 24==255)}} else null
            val calendarMark=if(role==CALENDAR_DAY)int().also{require(it in 0..3)} else -1
            val selectEditable=role==SELECT_ROOT && flag()
            val selectOpen=role==SELECT_ROOT && flag()
            val choices=if(role==CHOICE_LIST)LeafSelectModel.read(int,str) else null
            return GalleryStyle(role,variant,size,invalid,loading,tri,paths,initials,image,sample,
                commands,toastGeneration,toastMilliseconds,toastFallback,tooltipHelp,selected,toolCount,split,data,messageId,history,document,
                carousel,carouselButton,chart,workspace,workspacePanel,workspaceSplit,timeReadOnly,range,star,rgba,calendarMark,selectEditable,selectOpen,choices)
        }
        private fun decode(bytes:ByteArray):Bitmap? {
            if(bytes.isEmpty())return null
            val opts=BitmapFactory.Options().apply {inJustDecodeBounds=true}
            BitmapFactory.decodeByteArray(bytes,0,bytes.size,opts)
            val w=opts.outWidth;val h=opts.outHeight
            if(w !in 1..10000 || h !in 1..10000 || w.toLong()*h>32000000)return null
            opts.inJustDecodeBounds=false
            while(maxOf(w,h)>256*opts.inSampleSize.coerceAtLeast(1))
                opts.inSampleSize=2*opts.inSampleSize.coerceAtLeast(1)
            return BitmapFactory.decodeByteArray(bytes,0,bytes.size,opts)
        }
    }
    fun withSample(value:Int):GalleryStyle=GalleryStyle(role,variant,size,invalid,loading,tri,paths,initials,image,value,
        actions,toastGeneration,toastMilliseconds,toastFallback,tooltipHelp,selectedTab,toolbarCount,split,data,messageId,history,
        document,carousel,carouselCommand,chart,workspace,workspacePanel,workspaceSplit,timeReadOnly,range,star,rgba,calendarMark,
        selectEditable,selectOpen,choices)
    fun apply(view:View,label:String,c:List<Int>) {
        val (canvas,surface,ink,muted,accent)=c
        val onAccent=c[5];val danger=c[6];val line=c[7];val panel=c[8];val soft=c[9]
        val density=view.resources.displayMetrics.density
        fun px(dp:Int)=(density*dp).roundToInt()
        fun shape(fill:Int,stroke:Int=fill,radius:Int=6)=GradientDrawable().apply {
            setColor(fill);cornerRadius=px(radius).toFloat();setStroke(px(1),stroke)
        }
        if(role==THEME){view.setBackgroundColor(canvas);return}
        if(role==TAB_STRIP){(view as LeafTabStrip).install(label,actions,selectedTab,c,view.isEnabled);return}
        if(role==STEPPER_RAIL || role==P5_SCROLL || role==TOOLBAR_SCROLL){
            view.contentDescription=label;return
        }
        if(role==STATUS_BAR){
            view.background=shape(surface,line)
            view.contentDescription=label
            view.accessibilityLiveRegion=View.ACCESSIBILITY_LIVE_REGION_POLITE
            return
        }
        if(role==BUBBLE){view.background=shape(if(variant==3)soft else surface,line,8);return}
        if(role==CALENDAR || role==SELECT_ROOT)return
        if(role==CHOICE_LIST){(view as LeafSelectList).install(checkNotNull(choices),c);return}
        if(role==RANGE){(view as LeafRangeBar).install(label,checkNotNull(range),accent);return}
        if(role==COLOR_PREVIEW){(view as LeafColorPreview).install(label,checkNotNull(rgba));return}
        if(role==WORKSPACE || role==WORKSPACE_BODY){view.contentDescription=label;return}
        if(role==WORKSPACE_DIVIDER){
            view.contentDescription=label
            view.isFocusable=view.isEnabled
            view.setBackgroundColor(if(view.isEnabled)accent else line)
            return
        }
        if(role==CHART){(view as LeafChart).install(label,checkNotNull(chart));return}
        if(role==DOC_GUTTER){view.contentDescription=label;(view as TextView).setTextColor(muted);return}
        if(role==MESSAGE_VIEWPORT){view.contentDescription=label;return}
        if(role==DATA_VIRTUAL){view.contentDescription=label;return}
        if(role==DATA_LIST || role==DATA_TREE){(view as LeafDataList).install(label,checkNotNull(data),c);return}
        if(role==DATA_REPORT){(view as LeafDataReport).install(label,checkNotNull(data),c);return}
        if(role==DIVIDER){(view as LeafDivider).install(label,checkNotNull(split),c);return}
        if(role==TAB_PANEL){androidx.core.view.ViewCompat.setAccessibilityPaneTitle(view,label);return}
        if(role==POPOVER_CONTENT){view.background=shape(surface,line,8);return}
        if(role==DIALOG){view.background=shape(surface,line,12);androidx.core.view.ViewCompat.setAccessibilityPaneTitle(view,label);return}
        when(role){
            IMAGE->{(view as GalleryPicture).install(image,label,sample==1,muted);return}
            RADIOS,GROUP,ALERT->{
                view.contentDescription=label
                if(role!=RADIOS)view.background=shape(if(role==ALERT && variant==1)soft else surface,
                    if(role==ALERT && variant==1)danger else line)
                if(role==ALERT)view.accessibilityLiveRegion=View.ACCESSIBILITY_LIVE_REGION_POLITE
                return
            }
            SKELETON->{view.background=shape(line);view.alpha=sample/1000f
                view.importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_NO;return}
            SPINNER,RAIL->{
                (view as TextView).text="";view.contentDescription=label
                view.background=SampleDrawable(role==RAIL,sample,accent,line);return
            }
        }
        if(view !is TextView)return
        val color=when {
            !view.isEnabled || role in listOf(DESCRIPTION,DIALOG_DESCRIPTION,MESSAGE_CAPTION)->muted
            invalid || role==ERROR->danger
            role in listOf(BUTTON,MESSAGE_HISTORY,CAROUSEL_BUTTON) && variant in 0..1->onAccent
            role==BUTTON && variant==5->accent
            else->ink
        }
        view.setTextColor(color)
        view.includeFontPadding=false
        when(role){
            DISCLOSURE_TRIGGER->(view as LeafDisclosureButton).refreshIndicator()
            DIALOG_TITLE->{view.textSize=18f;view.setTypeface(view.typeface,Typeface.BOLD)}
            DIALOG_CLOSE->{
                view as Button
                view.text="×";view.contentDescription=label
                view.minWidth=0;view.minimumWidth=0;view.minHeight=0;view.minimumHeight=0
                view.setPadding(px(6),0,px(6),0)
            }
            BUTTON,POPOVER_TRIGGER,POPOVER_CLOSE,COMMAND_ITEM,MESSAGE_HISTORY,CAROUSEL_BUTTON,WORKSPACE_TAB,WORKSPACE_STRETCH,WORKSPACE_MENU,CALENDAR_DAY,SELECT_TRIGGER->{
                view as Button
                view.isAllCaps=false
                val fill=when { !view.isEnabled->panel;variant==0->accent;variant==1->danger
                    variant==2->surface;variant==3->panel;else->Color.TRANSPARENT }
                view.backgroundTintList=null
                val border=if(variant==2)line else fill
                val states=StateListDrawable().apply {
                    addState(intArrayOf(android.R.attr.state_focused),shape(fill,accent))
                    addState(intArrayOf(),shape(fill,border))
                }
                view.background=RippleDrawable(ColorStateList.valueOf(soft),states,null)
                view.minWidth=0;view.minimumWidth=0;view.minHeight=0;view.minimumHeight=0
                val pad=if(size>=4 || role==CALENDAR_DAY)0 else px(8)
                view.setPadding(pad,0,pad,0)
                val iconOnly=size>=4
                view.text=if(iconOnly)"" else label
                view.contentDescription=if(iconOnly || loading)label else null
                if(paths.isNotEmpty()){
                    val glyph=GalleryGlyph(paths,color,px(16))
                    if(iconOnly){
                        // A centered drawable (rather than hidden caption text).
                        view.foreground=glyph
                        view.foregroundGravity=Gravity.CENTER
                    }else{
                        view.setCompoundDrawablesWithIntrinsicBounds(glyph,null,null,null)
                        view.compoundDrawablePadding=px(4)
                    }
                }else{
                    view.foreground=null;view.setCompoundDrawables(null,null,null,null)
                }
            }
            INPUT,TEXTAREA,COMMAND_QUERY,READONLY_ANSWER,NUMBER_EDIT,TIME_EDIT,OTP_EDIT,DATE_EDIT,COMBO_QUERY->{
                view.setHintTextColor(muted)
                view.backgroundTintList=ColorStateList(arrayOf(intArrayOf(android.R.attr.state_focused),intArrayOf()),
                    intArrayOf(if(invalid)danger else accent,if(invalid)danger else line))
            }
            BADGE,TAG,KBD->{
                view.gravity=Gravity.CENTER
                view.background=when(role){BADGE->shape(if(variant==3)panel else accent,radius=12)
                    TAG->shape(soft,radius=4);else->shape(surface,line,3)}
                view.setPadding(px(4),0,px(4),0)
                if(role==BADGE && variant!=3)view.setTextColor(onAccent)
                if(role==KBD)view.typeface=Typeface.MONOSPACE
            }
            TOGGLE->{(view as ToggleButton).apply {textOn=label;textOff=label;text=label;isAllCaps=false}}
            TITLE,ALERT_TITLE->view.setTypeface(Typeface.DEFAULT,Typeface.BOLD)
            STAR->{
                view as LeafRatingStar
                view.buttonDrawable=null
                view.contentDescription=label
                view.text=if(star==2)"★" else "☆"
                view.gravity=Gravity.CENTER
                view.setTextColor(if(!view.isEnabled)muted else if(star==2)accent else ink)
                view.setPadding(0,0,0,0)
                view.minWidth=0;view.minimumWidth=0
                view.isFocusable=view.isEnabled
            }
            CHECK,SWITCH,RADIO->{
                val tint=ColorStateList(arrayOf(intArrayOf(android.R.attr.state_checked),intArrayOf()),intArrayOf(accent,muted))
                (view as CompoundButton).buttonTintList=tint
                if(view is Switch){view.thumbTintList=tint;view.trackTintList=ColorStateList.valueOf(line)}
            }
            AVATAR,ICON->{
                view.contentDescription=label
                view.gravity=Gravity.CENTER
                view.text=if(role==AVATAR && image==null && paths.isEmpty())initials else ""
                view.background=if(role==AVATAR) GradientDrawable().apply { shape=GradientDrawable.OVAL;setColor(soft) } else null
                view.clipToOutline=role==AVATAR
                view.foreground=if(image!=null)AvatarImage(image) else if(paths.isNotEmpty())
                    GalleryGlyph(paths,color,px(16)) else null
                view.foregroundGravity=if(image!=null)Gravity.FILL else Gravity.CENTER
            }
        }
    }
}

internal class GalleryGlyph(private val paths:List<Pair<Path,Boolean>>,private val ink:Int,private val edge:Int):Drawable(){
    private val paint=Paint(Paint.ANTI_ALIAS_FLAG).apply {color=ink;strokeWidth=1.5f
        strokeJoin=Paint.Join.ROUND;strokeCap=Paint.Cap.ROUND}
    override fun getIntrinsicWidth()=edge
    override fun getIntrinsicHeight()=edge
    override fun draw(c:Canvas){
        val save=c.save()
        c.translate(bounds.left.toFloat(),bounds.top.toFloat());c.scale(bounds.width()/16f,bounds.height()/16f)
        for((path,filled) in paths){paint.style=if(filled)Paint.Style.FILL else Paint.Style.STROKE;c.drawPath(path,paint)}
        c.restoreToCount(save)
    }
    override fun setAlpha(alpha:Int){paint.alpha=alpha}
    override fun setColorFilter(filter:ColorFilter?){paint.colorFilter=filter}
    @Deprecated("Deprecated in Java") override fun getOpacity()=PixelFormat.TRANSLUCENT
}
private class AvatarImage(private val bitmap:Bitmap):Drawable(){
    private val paint=Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    override fun draw(c:Canvas){
        val scale=maxOf(bounds.width()/bitmap.width.toFloat(),bounds.height()/bitmap.height.toFloat())
        val w=bitmap.width*scale/2;val h=bitmap.height*scale/2
        val x=bounds.exactCenterX();val y=bounds.exactCenterY()
        c.drawBitmap(bitmap,null,RectF(x-w,y-h,x+w,y+h),paint)
    }
    override fun setAlpha(alpha:Int){paint.alpha=alpha}
    override fun setColorFilter(filter:ColorFilter?){paint.colorFilter=filter}
    @Deprecated("Deprecated in Java") override fun getOpacity()=PixelFormat.TRANSLUCENT
}

internal class GalleryPicture(context:android.content.Context):FrameLayout(context){
    private val picture=ImageView(context)
    private val fallback=TextView(context)
    init {addView(picture,LayoutParams(-1,-1));addView(fallback,LayoutParams(-1,-1))}
    fun install(bitmap:Bitmap?,label:String,cover:Boolean,color:Int){
        picture.scaleType=if(cover)ImageView.ScaleType.CENTER_CROP else ImageView.ScaleType.FIT_CENTER
        picture.setImageBitmap(bitmap)
        picture.contentDescription=label
        picture.visibility=if(bitmap==null)View.GONE else View.VISIBLE
        fallback.visibility=if(bitmap==null)View.VISIBLE else View.GONE
        fallback.text=label;fallback.setTextColor(color)
    }
}

/** Paint only the accepted shared timeline sample. No native animator to outlive the page. */
private class SampleDrawable(val rail:Boolean,val angle:Int,val ink:Int,val track:Int):Drawable(){
    private val paint=Paint(Paint.ANTI_ALIAS_FLAG)
    override fun draw(canvas:Canvas){
        val r=RectF(bounds);paint.color=track
        if(rail){
            canvas.drawRoundRect(r,r.height()/2,r.height()/2,paint)
            val w=r.width()/3
            r.left+=(r.width()-w)*angle/360f;r.right=r.left+w;paint.color=ink
            canvas.drawRoundRect(r,r.height()/2,r.height()/2,paint)
        }else{
            paint.style=Paint.Style.STROKE;paint.strokeWidth=minOf(r.width(),r.height())/7
            r.inset(paint.strokeWidth/2,paint.strokeWidth/2)
            canvas.drawOval(r,paint);paint.color=ink;canvas.drawArc(r,angle.toFloat(),100f,false,paint)
        }
    }
    override fun setAlpha(alpha:Int){paint.alpha=alpha}
    override fun setColorFilter(filter:ColorFilter?){paint.colorFilter=filter}
    @Deprecated("Deprecated in Java") override fun getOpacity()=PixelFormat.TRANSLUCENT
}
