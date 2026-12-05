(* Every platform has a look: Firefox on a Mac is HIG, Chrome on a Mac and a
   WebView are Material (keyword: platform look) *)
fn _static_matched (): @(look, look, look) =
  @(look_of(LookEngineGecko(), LookOsMacOs(), LookShellBrowser()),
    look_of(LookEngineBlink(), LookOsMacOs(), LookShellBrowser()),
    look_of(LookEngineBlink(), LookOsIos(), LookShellWebView()))
