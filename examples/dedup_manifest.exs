# mix run examples/dedup_manifest.exs [OLD NEW]
# A local, in-memory content-addressed store built on FastCDC. Storage is the caller's job.
{old, new} =
  case System.argv() do
    [old, new] ->
      {old, new}

    _ ->
      :rand.seed(:exsss, {1, 2, 3})
      data = :rand.bytes(4 * 1_048_576)
      <<head::binary-size(1_000_000), tail::binary>> = data
      dir = Path.join(System.tmp_dir!(), "fastcdc-example-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "v1"), data)
      File.write!(Path.join(dir, "v2"), [head, "a few inserted bytes", tail])
      {Path.join(dir, "v1"), Path.join(dir, "v2")}
  end

{:ok, profile} = FastCDC.profile()

# The key is algorithm + digest + length, never the fingerprint.
put = fn path, store ->
  path
  |> FastCDC.file_stream(profile: profile, hash: :blake3)
  |> Enum.map_reduce(store, fn chunk, store ->
    key = {chunk.digest_algorithm, chunk.digest, chunk.length}
    {key, Map.put_new(store, key, chunk.data)}
  end)
end

{manifest_v1, store} = put.(old, %{})
stored_v1 = map_size(store)
{manifest_v2, store} = put.(new, store)

for {path, manifest} <- [{old, manifest_v1}, {new, manifest_v2}] do
  true = IO.iodata_to_binary(Enum.map(manifest, &Map.fetch!(store, &1))) == File.read!(path)
end

new_chunks = map_size(store) - stored_v1
IO.puts("v1: #{length(manifest_v1)} chunks; v2: #{length(manifest_v2)} chunks, #{new_chunks} new")
