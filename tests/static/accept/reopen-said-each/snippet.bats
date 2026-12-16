(* Each failed reopen said as the cause of its own number (quire#1448): the control of reopen-said-folded *)
fn _static_reopen_said {c:int | 2 <= c; c <= 10} (opening: book_opening(c)): reopen_failure(c) =
  case+ opening of
  | BookNotStored() => BookFileLost()
  | BookFileEmpty() => BookFileEmptied()
  | BookNoContainer() => StoredNoContainer()
  | BookSplitArchive() => StoredSplit()
  | BookOtherCompression() => StoredCompression()
  | BookContainerNotRead() => StoredContainerDamaged()
  | BookNoPackagePath() => StoredNoPackagePath()
  | BookNoPackage() => StoredNoPackage()
  | BookPackageNotRead() => StoredPackageDamaged()
