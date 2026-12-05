import std/[options, unittest]
import leaf/[core, styles, backend, native_theme, host_protocol]
import leaf/ui/[avatar, icons]
import leaf/backends/win32/capabilities

suite "gallery avatars and vector icons":
  test "name rules preserve single Unicode characters and bounded initials":
    check avatarInitials("林") == "林"
    check avatarInitials("  林知远 ") == "林"
    check avatarInitials("Lin Yi") == "LY"
    check avatarInitials("alice") == "A"
    check avatarInitials("  ") == ""
    let empty = normalizeProps(avatar(" "))
    check empty.control.buttonIcon == ButtonIcon.person
    check empty.layout.height.get.value == 36
    check empty.accessibility.label.get == "默认头像"
  test "native avatar retains full accessible name independently of displayed initials":
    for (name, accessible, initials) in [
        ("　林知远\u00A0", "林知远", "林"),
        ("\u00A0Ada　Lovelace ", "Ada　Lovelace", "AL"),
        ("  Ada 中 ", "Ada 中", "A中")]:
      check avatarInitials(name) == initials
      let node = avatar(name)
      for policy in [nativeStrict,hostCompatible]:
        let props = normalizeHostProps(node,policy).normalized
        check props.accessibility.label == some(accessible)
        check props.layout.width.get.value == 36
        check props.layout.height.get.value == 36
        check props.control.buttonIcon == ButtonIcon.none
    for blank in ["", " \n\t", "　", "\u00A0　"]:
      check avatarInitials(blank) == ""
      let props = normalizeProps(avatar(blank))
      check props.accessibility.label == some("默认头像")
      check props.control.buttonIcon == ButtonIcon.person

  test "icon rejects absent names and allows every supported vector":
    for blank in ["", " \t\r\n ", "　", "\u00A0", "\u00A0　"]:
      expect UiError: discard icon(ButtonIcon.close,blank)
    expect UiError: discard icon(ButtonIcon.none,"可访问标签")
    for glyph in ButtonIcon:
      if glyph == ButtonIcon.none: continue
      let props = normalizeProps(icon(glyph,"图标 " & $glyph))
      check props.control.buttonIcon == glyph
      check props.accessibility.label == some("图标 " & $glyph)

  test "icon uses required typed vector presentation rather than a text glyph":
    let sample = icon(ButtonIcon.close, "关闭")
    let props = normalizeProps(sample)
    check props.control.buttonIcon == ButtonIcon.close
    check props.layout.height.get.value == 16
    check props.accessibility.label.get == "关闭"
    # The vector presentation is an engine capability, so every skinned
    # family accepts it and only the classic system theme refuses it.
    for theme in [shadcnLight, matsuDark, leafLight]:
      check checkTypedCapabilities("icon", sample.kind, props, win32Capabilities(theme), strict).len == 0
    expect UiError:
      discard checkTypedCapabilities("icon", sample.kind, props, win32Capabilities(systemTheme), strict)
