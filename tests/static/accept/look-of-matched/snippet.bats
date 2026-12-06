(* Every platform and every choice has a look: Firefox on a Mac is HIG,
   Chrome on a Mac and a WebView are Material, and a look chosen in
   Settings is that look on any platform (keyword: platform look) *)
fn _static_matched (): @(look, look, look, look) =
  @(look_of(LookAsDevice(), LookEngineGecko(), LookOsMacOs(), LookShellBrowser()),
    look_of(LookAsDevice(), LookEngineBlink(), LookOsMacOs(), LookShellBrowser()),
    look_of(LookAsDevice(), LookEngineBlink(), LookOsIos(), LookShellWebView()),
    look_of(LookAlwaysHig(), LookEngineBlink(), LookOsWindows(), LookShellBrowser()))
