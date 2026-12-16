(* A split archive answered as one with no container.xml, two causes of a reopen folded into one (quire#1448) *)
fn _static_reopen_failed {c:int} (cause: archive_failure(true, c)): book_opening(c) =
  case+ cause of
  | NoContainer() => BookNoContainer()
  | SplitArchive() => BookNoContainer()
  | OtherCompression() => BookOtherCompression()
  | ContainerNotRead() => BookContainerNotRead()
  | NoPackagePath() => BookNoPackagePath()
  | NoPackage() => BookNoPackage()
  | PackageNotRead() => BookPackageNotRead()
