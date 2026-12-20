## Small constructors used by Tabora's view models. NimUI's explorer keeps
## similar helpers in its example code; they are not part of the toolkit.

import nimui/util/variant

proc v*(s: string): Variant = toVariant(s)
proc v*(i: int): Variant = toVariant(i)
proc v*(i: int64): Variant = toVariant(int(i))
proc v*(f: float): Variant = toVariant(f)
proc v*(b: bool): Variant = toVariant(b)

proc obj*(pairs: openArray[(string, Variant)]): Variant =
  result = newObjectVariant()
  for (key, value) in pairs:
    result.setField(key, value)
