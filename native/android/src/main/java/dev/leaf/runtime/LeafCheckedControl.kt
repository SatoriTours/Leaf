package dev.leaf.runtime

import android.content.Context
import android.widget.CheckBox
import android.widget.CompoundButton
import android.widget.Switch

/** Per-native-control facts/guard. Never shared across sibling controls. */
internal class CheckedBinding(private val view:CompoundButton,
                              private val changed:(Long,Boolean)->Boolean) {
    var generation=0L
        private set
    private var setterDepth=0
    private var active=false
    private var dirty=false
    init {
        view.setOnCheckedChangeListener { _,value ->
            if(setterDepth==0) {
                if(active) {
                    if(!changed(generation,value))install(generation){write(!value)}
                } else dirty=true
            }
        }
    }
    fun install(binding:Long,body:()->Unit) {
        require(binding>0)
        generation=binding
        setterDepth++
        try { body() } finally { setterDepth-- }
    }
    fun write(value:Boolean) {
        if(view.isChecked!=value) view.isChecked=value
    }
    fun active(value:Boolean) {
        val was=active
        active=value
        if(value && !was && dirty) {
            dirty=false
            changed(generation,view.isChecked)
        }
    }
}
internal interface LeafCheckedControl { val checkedBinding:CheckedBinding }
internal class LeafCheckBox(context:Context,fact:(CompoundButton,Long,Boolean)->Boolean)
    : CheckBox(context),LeafCheckedControl {
    override val checkedBinding=CheckedBinding(this) { binding,value -> fact(this,binding,value) }
}
@Suppress("DEPRECATION")
internal class LeafSwitch(context:Context,fact:(CompoundButton,Long,Boolean)->Boolean)
    : Switch(context),LeafCheckedControl {
    override val checkedBinding=CheckedBinding(this) { binding,value -> fact(this,binding,value) }
}

/** Standard tri-state has its own typed fact; the old Boolean listener must
 * never turn mixed into unchecked. Only an admitted fact changes native state. */
internal class LeafTriCheck(context:Context,private val fact:(LeafTriCheck,Long,Int)->Boolean)
    : CheckBox(context),LeafCheckedControl {
    override val checkedBinding=CheckedBinding(this){_,_->true}
    private val stock=buttonDrawable
    private var value=0
    fun writeState(state:Int){
        require(state in 0..2);value=state;isChecked=state==1
        buttonDrawable=if(state==2){
            val path=android.graphics.Path().apply {moveTo(3f,8f);lineTo(13f,8f)}
            GalleryGlyph(listOf(path to false),currentTextColor,(16*resources.displayMetrics.density).toInt())
        }else stock
        androidx.core.view.ViewCompat.setStateDescription(this,when(state){0->"未选中";1->"选中";else->"部分选中"})
    }
    override fun toggle(){
        val next=(value+1)%3
        if(isEnabled && checkedBinding.generation>0 && fact(this,checkedBinding.generation,next))
            checkedBinding.install(checkedBinding.generation){writeState(next)}
    }
}

internal class LeafRadio(context:Context,fact:(CompoundButton,Long,Boolean)->Boolean)
    : android.widget.RadioButton(context),LeafCheckedControl {
    override val checkedBinding=CheckedBinding(this) {binding,value->fact(this,binding,value)}
}
internal class LeafToggle(context:Context,fact:(CompoundButton,Long,Boolean)->Boolean)
    : android.widget.ToggleButton(context),LeafCheckedControl {
    override val checkedBinding=CheckedBinding(this) {binding,value->fact(this,binding,value)}
}
