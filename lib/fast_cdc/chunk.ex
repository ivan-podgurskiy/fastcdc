defmodule FastCDC.Chunk do
  @moduledoc """
  One chunk.

  `fingerprint` is the upstream Gear fingerprint. It may be 0 for a short tail and is **not** a content
  identity or a cryptographic hash. Identify content by `digest_algorithm`, `digest` and `length`.
  """

  @enforce_keys [:offset, :length, :fingerprint, :digest_algorithm, :digest, :data]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          offset: non_neg_integer(),
          length: pos_integer(),
          fingerprint: non_neg_integer(),
          digest_algorithm: :none | :sha256 | :blake3,
          digest: <<_::256>> | nil,
          data: binary() | nil
        }
end
