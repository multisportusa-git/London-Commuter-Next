// R-INT (10 Dec): the source locator lives in LCCore (`SourceTreeSupport`) so both packages' suites use the one helper
// (LCCore's DomainTests cannot depend on LCApple). Re-exported so `import TestSupport` keeps giving `SourceTree`.
@_exported import SourceTreeSupport
