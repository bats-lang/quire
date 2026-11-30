  val () = raw(sheet, "@font-face{font-family:'Quire Math Default';src:url(latinmodern-math.otf) format('opentype')}")
  val () = raw(sheet, "@layer reader-base{:where(math){font-family:'Quire Math Default',math}}")
