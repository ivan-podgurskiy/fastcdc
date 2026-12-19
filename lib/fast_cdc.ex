defmodule FastCDC do
  @moduledoc """
  Content-defined chunking with FastCDC v2020.

      {:ok, chunks} = FastCDC.chunk(binary, hash: :sha256)

      FastCDC.file_stream("large.bin", hash: :blake3)
      |> Enum.each(fn chunk -> store(chunk.digest, chunk.data) end)

  ## Boundary options

  | option | default | accepted |
  |---|---:|---|
  | `:min_size` | 16 KiB | even integer, 64 B to 1 MiB |
  | `:avg_size` | 64 KiB | even integer, 256 B to 4 MiB |
  | `:max_size` | 256 KiB | even integer, 1 KiB to 16 MiB |
  | `:normalization` | 1 | 0 to 3 |
  | `:seed` | 0 | 0 to 2^64-1 |

  `min_size <= avg_size <= max_size`. Processing functions take these directly, or `:profile` with a
  `FastCDC.Profile`, not both.

  ## Processing options

  | option | default | accepted |
  |---|---|---|
  | `:hash` | `:none` | `:none`, `:sha256`, `:blake3` |
  | `:return` | `:metadata` in `chunk/2`, `:data` in streams | `:metadata`, `:data` |
  | `:max_input_bytes` | 64 MiB | `chunk/2` only, up to 256 MiB |
  | `:max_chunks` | 65536 | `chunk/2` only, up to 1048576 |
  | `:max_fragment_bytes` | 1 MiB | streams only, up to 16 MiB |
  | `:read_size` | 256 KiB | `file_stream/2` only, up to `:max_fragment_bytes` |
  """

  alias FastCDC.{Chunk, Cutter, Error, Options, Profile}

  @doc "Builds a validated boundary profile."
  @spec profile(keyword()) :: {:ok, Profile.t()} | {:error, Error.t()}
  def profile(opts \\ []) do
    with {:ok, %{profile: profile}} <- Options.parse(opts, :profile), do: {:ok, profile}
  end

  @doc """
  Chunks a binary that is already in memory.

  Options are checked first, then the input type, then its size. No partial list is ever returned.
  """
  @spec chunk(binary(), keyword()) :: {:ok, [Chunk.t()]} | {:error, Error.t()}
  def chunk(input, opts \\ []) do
    with {:ok, config} <- Options.parse(opts, :chunk),
         :ok <- check_input(input, config.max_input_bytes) do
      eager(input, 0, 0, config, [])
    end
  end

  @doc """
  Lazily chunks an enumerable of binaries. The result does not depend on how the bytes are fragmented.

  Raises `FastCDC.Error` here for invalid options, and during enumeration for invalid fragments. Chunks
  emitted before an error are valid, but commit a manifest only after enumeration finishes.

  Buffers about `2 * max_size + max_fragment_bytes`, so the first chunk of a slow source waits until that
  much has arrived or the source ends.
  """
  @spec stream(Enumerable.t(), keyword()) :: Enumerable.t()
  def stream(source, opts \\ []), do: FastCDC.Stream.run(source, parse!(opts, :stream))

  @doc """
  `stream/2` over a file, read with `File.stream!`. File errors are the standard `File.Error`.
  """
  @spec file_stream(Path.t(), keyword()) :: Enumerable.t()
  def file_stream(path, opts \\ []) do
    config = parse!(opts, :file_stream)
    FastCDC.Stream.run(open(path, config.read_size), config)
  end

  # The argument order of File.stream!/3 changed in Elixir 1.16.
  if Version.match?(System.version(), ">= 1.16.0") do
    defp open(path, read_size), do: File.stream!(path, read_size)
  else
    defp open(path, read_size), do: File.stream!(path, [], read_size)
  end

  defp parse!(opts, kind) do
    case Options.parse(opts, kind) do
      {:ok, config} -> config
      {:error, error} -> raise error
    end
  end

  defp check_input(input, _limit) when not is_binary(input), do: {:error, %Error{code: :invalid_input}}

  defp check_input(input, limit) when byte_size(input) > limit,
    do: {:error, %Error{code: :input_too_large, details: %{size: byte_size(input), limit: limit}}}

  defp check_input(_input, _limit), do: :ok

  defp eager(input, offset, _count, _config, acc) when offset == byte_size(input),
    do: {:ok, Enum.reverse(acc)}

  defp eager(_input, _offset, count, %{max_chunks: count}, _acc),
    do: {:error, %Error{code: :result_limit_exceeded, details: %{limit: count}}}

  defp eager(input, offset, count, config, acc) do
    rest = byte_size(input) - offset
    size = min(config.profile.max_size, rest)

    case Cutter.cut(binary_part(input, offset, size), rest == size, offset, config) do
      {:ok, chunk} -> eager(input, offset + chunk.length, count + 1, config, [chunk | acc])
      {:error, error} -> {:error, error}
    end
  end
end
