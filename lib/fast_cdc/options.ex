defmodule FastCDC.Options do
  @moduledoc false

  alias FastCDC.{Error, Profile}

  @mib 1_048_576

  @processing [:profile, :hash, :return] ++ Profile.fields()

  @allowed %{
    profile: Profile.fields(),
    chunk: @processing ++ [:max_input_bytes, :max_chunks],
    stream: @processing ++ [:max_fragment_bytes],
    file_stream: @processing ++ [:max_fragment_bytes, :read_size]
  }

  @spec parse(term(), :profile | :chunk | :stream | :file_stream) :: {:ok, map()} | {:error, Error.t()}
  def parse(opts, kind) do
    with :ok <- check_keys(opts, @allowed[kind]),
         {:ok, profile} <- profile(opts),
         {:ok, config} <- extras(Map.new(opts), kind) do
      {:ok, Map.put(config, :profile, profile)}
    end
  end

  defp check_keys(opts, allowed) do
    if Keyword.keyword?(opts) do
      keys = Keyword.keys(opts)

      case Enum.reject(keys, &(&1 in allowed)) do
        [unknown | _] -> invalid(unknown)
        [] -> check_duplicates(keys)
      end
    else
      invalid(:options)
    end
  end

  defp check_duplicates(keys) do
    case keys -- Enum.uniq(keys) do
      [] -> :ok
      [dup | _] -> invalid(dup)
    end
  end

  defp profile(opts) do
    {boundary, rest} = Keyword.split(opts, Profile.fields())

    case Keyword.fetch(rest, :profile) do
      :error ->
        profile = struct(Profile, boundary)

        case Profile.validate(profile) do
          :ok -> {:ok, profile}
          {:error, field} -> invalid(field)
        end

      {:ok, _} when boundary != [] ->
        invalid(:profile)

      {:ok, %Profile{} = profile} ->
        case Profile.validate(profile) do
          :ok -> {:ok, profile}
          {:error, field} -> {:error, %Error{code: :invalid_profile, details: %{field: field}}}
        end

      {:ok, _} ->
        {:error, %Error{code: :invalid_profile, details: %{field: :profile}}}
    end
  end

  defp extras(_opts, :profile), do: {:ok, %{}}

  defp extras(opts, kind) do
    config = %{
      hash: Map.get(opts, :hash, :none),
      return: Map.get(opts, :return, if(kind == :chunk, do: :metadata, else: :data)),
      max_input_bytes: Map.get(opts, :max_input_bytes, 64 * @mib),
      max_chunks: Map.get(opts, :max_chunks, 65_536),
      max_fragment_bytes: Map.get(opts, :max_fragment_bytes, @mib),
      read_size: Map.get(opts, :read_size, 262_144)
    }

    cond do
      config.hash not in [:none, :sha256, :blake3] -> invalid(:hash)
      config.return not in [:metadata, :data] -> invalid(:return)
      not limit?(config.max_input_bytes, 256 * @mib) -> invalid(:max_input_bytes)
      not limit?(config.max_chunks, @mib) -> invalid(:max_chunks)
      not limit?(config.max_fragment_bytes, 16 * @mib) -> invalid(:max_fragment_bytes)
      kind == :file_stream and not limit?(config.read_size, config.max_fragment_bytes) -> invalid(:read_size)
      true -> {:ok, config}
    end
  end

  defp limit?(n, max), do: is_integer(n) and n > 0 and n <= max

  defp invalid(option), do: {:error, %Error{code: :invalid_options, details: %{option: option}}}
end
