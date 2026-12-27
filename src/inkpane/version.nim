import std/strutils

const AppVersion* = staticRead("../../Inkpane.nimble").split('"')[1]
  ## Version shared with the package manifest.
