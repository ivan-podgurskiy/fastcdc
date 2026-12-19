defmodule FastCDC.Profile do
  @moduledoc """
  Boundary profile. Persist every field in manifests: boundaries depend on all of them.

  `avg_size` is a target, not a guaranteed mean.
  """

  @algorithm "fastcdc-v2020-rs/1"

  defstruct algorithm: @algorithm,
            min_size: 16_384,
            avg_size: 65_536,
            max_size: 262_144,
            normalization: 1,
            seed: 0

  @type t :: %__MODULE__{
          algorithm: String.t(),
          min_size: pos_integer(),
          avg_size: pos_integer(),
          max_size: pos_integer(),
          normalization: 0..3,
          seed: non_neg_integer()
        }

  @fields [:min_size, :avg_size, :max_size, :normalization, :seed]

  @doc false
  def fields, do: @fields

  @doc false
  # Returns :ok or {:error, offending_field}.
  def validate(%__MODULE__{} = p) do
    cond do
      Map.keys(p) -- Map.keys(%__MODULE__{}) != [] or map_size(p) != map_size(%__MODULE__{}) ->
        {:error, :profile}

      p.algorithm != @algorithm ->
        {:error, :algorithm}

      not size?(p.min_size, 64, 1_048_576) ->
        {:error, :min_size}

      not size?(p.avg_size, 256, 4_194_304) or p.avg_size < p.min_size ->
        {:error, :avg_size}

      not size?(p.max_size, 1024, 16_777_216) or p.max_size < p.avg_size ->
        {:error, :max_size}

      p.normalization not in 0..3 ->
        {:error, :normalization}

      not (is_integer(p.seed) and p.seed >= 0 and p.seed <= 0xFFFF_FFFF_FFFF_FFFF) ->
        {:error, :seed}

      true ->
        :ok
    end
  end

  defp size?(n, low, high), do: is_integer(n) and n >= low and n <= high and rem(n, 2) == 0
end
