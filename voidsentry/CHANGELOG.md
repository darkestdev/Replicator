### 0.2.0:
- The dynamic serializer (`Dynamic` and `Any`) is rewritten. It packs and reads values directly, without a node for each
  of them: about 4 to 14 times faster in both directions, and nothing is created except what is read.
- Whole numbers from 0 to 255 take 2 bytes (new type sign 28) instead of 3, strings up to 255 bytes one byte less.
- Buffers can be sent as values (new type sign 29).
- Fixed: a table with a list part and names lost the names. All keys arrive now.
- Fixed: colours lost up to one step of 255 in each channel.
- Fixed: a damaged message could make the receiver reserve room for tables it did not hold.
- Added `VoidSentry.Wire`: sends the messages of a frame together, reliable or quick. Struktura and Replicator use it.
- Type signs 1 to 27 are unchanged, so old payloads still read. A payload written by 0.2.0 cannot be read by older
  versions, so the server and client of a game must run the same version.

### 0.1.0 (darkestdev fork of elentium/voidsentry 0.0.7):
- Fixed: the dynamic serializer (`Dynamic`, `Any`, and so the arguments Replicator and Struktura send) packed every
  whole number above 2^31 - 1 and every non-integer as a 32-bit float, which rounds them. A UserId such as
  2251380932 arrived as 2251380992 and `workspace:GetServerTimeNow()` lost about two minutes of precision.
- Whole numbers from 2^31 to 2^32 - 1 now use the existing `UInt32` type (new type sign 26). Same 4 bytes as before.
- A number that a float32 cannot hold exactly now uses the existing `Float64` type (new type sign 27, 8 bytes).
  Numbers float32 holds exactly (0.5, 1.5, 2^40) keep the 4 byte `Float32` encoding. So fractions such as 0.1 now
  cost 4 more bytes than before; everything small and whole costs exactly what it did.
- Type signs 1 to 25 are unchanged, so old payloads still read. A payload written with the new signs cannot be read
  by 0.0.7, so the server and client of a game must run the same version.
- Added `tests/run.luau`, an offline test (`lune run tests/run` from this folder).

### 0.0.7:
- Added new type (Instance)
- Reworked serializers for better performance

### 0.0.6:
- Fixed default.project.json

### 0.0.5:
- Created github repo & documentation, published the package

### 0.0.4:
- changed some type names (e.g, Short -> Int16)

### 0.0.3:
- fixed the way any type handled enums
- small optimizations
- better comments

### 0.0.2:
- Improved README
- Optimized Array, ArrayTiny, ArrayFixed types
- Removed redundancy & inconsistencies

### 0.0.1 [release]