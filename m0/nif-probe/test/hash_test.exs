# Vectors: SHA-256 "abc" (FIPS 180-2), BLAKE3 official test_vectors.json (byte i = i rem 251).
# Contract under test: cut(window, min, avg, max, level, seed, hash) -> {{fingerprint, digest}, length}
defmodule M0ProbeHashTest do
  use ExUnit.Case

  defp cut(window, hash), do: M0Probe.cut(window, 64, 256, 2048, 1, 0, hash)
  defp pattern(n), do: for(i <- 0..(n - 1), into: "", do: <<rem(i, 251)>>)
  defp hex(string), do: Base.decode16!(string, case: :lower)

  test "known vectors" do
    assert {{_, digest}, 3} = cut("abc", :sha256)
    assert digest == hex("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

    # shorter than min_size, so the whole window is one chunk
    for {n, expected} <- [
          {1, "2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213"},
          {63, "e9bc37a594daad83be9470df7f7b3798297c3d834ce80ba85d6e207627b7db7b"}
        ] do
      assert {{_, digest}, ^n} = cut(pattern(n), :blake3)
      assert digest == hex(expected)
    end
  end

  test "digest covers exactly the chunk, not the window, and does not move the cut" do
    :rand.seed(:exsss, {7, 8, 9})
    window = :rand.bytes(2048)
    {{fingerprint, nil}, length} = cut(window, :none)
    assert length < byte_size(window)
    chunk = binary_part(window, 0, length)

    assert cut(window, :sha256) == {{fingerprint, :crypto.hash(:sha256, chunk)}, length}
    assert {{^fingerprint, digest}, ^length} = cut(window, :blake3)
    # no independent BLAKE3 here: compare with hashing the chunk on its own
    assert {{_, ^digest}, ^length} = cut(chunk, :blake3)
  end

  test "unknown hash is rejected" do
    assert_raise ArgumentError, fn -> cut("abc", :md5) end
  end
end
