defmodule FastCDC.Cutter do
  @moduledoc false
  # The one path from a window to a Chunk, shared by eager and streamed chunking.

  alias FastCDC.{Chunk, Error, Native}

  def cut(window, eof?, offset, %{profile: p} = config) do
    case Native.cut_window(
           window,
           p.min_size,
           p.avg_size,
           p.max_size,
           p.normalization,
           p.seed,
           config.hash,
           eof?
         ) do
      {:ok, {length, fingerprint, digest}} ->
        {:ok,
         %Chunk{
           offset: offset,
           length: length,
           fingerprint: fingerprint,
           digest_algorithm: config.hash,
           digest: digest,
           # A copy, so that a kept chunk does not retain the source binary.
           data: if(config.return == :data, do: :binary.copy(binary_part(window, 0, length)))
         }}

      {:error, reason} ->
        {:error, %Error{code: :native_error, details: %{reason: reason}}}
    end
  rescue
    # The library failed to load (module unavailable or stub still in place).
    error in [UndefinedFunctionError, ErlangError] ->
      {:error, %Error{code: :native_error, details: %{reason: error.__struct__}}}
  end
end
