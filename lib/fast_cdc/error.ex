defmodule FastCDC.Error do
  @moduledoc """
  Error returned by eager functions and raised by lazy ones. Match on `code`.

    * `:invalid_options` - unknown or repeated key, wrong type, out of range, conflicting options
    * `:invalid_profile` - unknown algorithm or invalid manually built profile
    * `:invalid_input` - eager input is not a binary
    * `:input_too_large` - eager input exceeds `:max_input_bytes`
    * `:invalid_fragment` - a stream source yielded something other than a binary
    * `:fragment_too_large` - a stream fragment exceeds `:max_fragment_bytes`
    * `:result_limit_exceeded` - eager chunk count would exceed `:max_chunks`
    * `:native_error` - the native library failed or is not loaded

  `details` never contains input data.
  """

  defexception [:code, details: %{}]

  @type code ::
          :invalid_options
          | :invalid_profile
          | :invalid_input
          | :input_too_large
          | :invalid_fragment
          | :fragment_too_large
          | :result_limit_exceeded
          | :native_error

  @type t :: %__MODULE__{code: code(), details: map()}

  @impl true
  def message(%{code: code, details: details}), do: "FastCDC #{code}: #{describe(code)} #{inspect(details)}"

  defp describe(:invalid_options), do: "invalid options"
  defp describe(:invalid_profile), do: "unknown or invalid profile"
  defp describe(:invalid_input), do: "input must be a binary"
  defp describe(:input_too_large), do: "input exceeds :max_input_bytes; raise it or use stream/2"
  defp describe(:invalid_fragment), do: "stream source must yield binaries"
  defp describe(:fragment_too_large), do: "fragment exceeds :max_fragment_bytes; split it upstream"
  defp describe(:result_limit_exceeded), do: "more chunks than :max_chunks"

  defp describe(:native_error),
    do:
      "native library failed; if it is not loaded, check that your platform is supported " <>
        "or build from source with FASTCDC_BUILD=1 and Rust installed"
end
