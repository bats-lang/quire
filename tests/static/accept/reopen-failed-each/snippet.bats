(* Each cause a reopen's archive can answer as the outcome of its own number, and no other cause (quire#1448): the
   control of reopen-failed-folded *)
fn _static_reopen_failed {c:int} (cause: archive_failure(true, c)): book_opening(c) =
  case+ cause of
  | NoContainer() => BookNoContainer()
  | SplitArchive() => BookSplitArchive()
  | OtherCompression() => BookOtherCompression()
  | ContainerNotRead() => BookContainerNotRead()
  | NoPackagePath() => BookNoPackagePath()
  | NoPackage() => BookNoPackage()
  | PackageNotRead() => BookPackageNotRead()
