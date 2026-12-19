# M0 spike of the lazy cursor (PRD 7.3). Not the public API.
# `cut` stands in for the NIF: window -> {fingerprint, length}.
defmodule CursorProbe do
  defmodule Error do
    defexception [:code]
    def message(%{code: code}), do: "cursor error: #{code}"
  end

  def stream(source, opts) do
    max = Keyword.fetch!(opts, :max_size)
    max_fragment = Keyword.fetch!(opts, :max_fragment_bytes)
    cut = Keyword.fetch!(opts, :cut)

    Stream.resource(
      fn ->
        reducer = fn element, _ -> {:suspend, {:element, element}} end

        %{
          next: &Enumerable.reduce(source, &1, reducer),
          started?: false,
          buffer: "",
          offset: 0,
          filling?: true,
          eof?: false,
          failure: nil,
          max: max,
          max_fragment: max_fragment,
          cut: cut
        }
      end,
      &step/1,
      &close/1
    )
  end

  # One upstream pull or one cut per call, so close/1 never sees a stale continuation.
  defp step(%{eof?: false, filling?: true} = s), do: pull(s)
  defp step(%{eof?: true, buffer: ""} = s), do: {:halt, s}
  defp step(s), do: emit(s)

  defp pull(s) do
    case s.next.({:cont, :none}) do
      {:suspended, {:element, element}, next} ->
        append(%{s | next: next, started?: true}, element)

      {:suspended, :none, next} ->
        {[], %{s | next: next, started?: true}}

      # Some sources (Stream.take) hand over the last element together with done/halted.
      {tag, {:element, element}} when tag in [:done, :halted] ->
        append(%{s | next: nil, eof?: true}, element)

      {tag, :none} when tag in [:done, :halted] ->
        {[], %{s | next: nil, eof?: true}}
    end
  catch
    # The source raised: it has cleaned up itself, so its continuation is dead.
    kind, reason -> {:halt, %{s | next: nil, failure: {kind, reason, __STACKTRACE__}}}
  end

  defp append(s, fragment) do
    cond do
      not is_binary(fragment) ->
        fail(s, %Error{code: :invalid_fragment})

      byte_size(fragment) > s.max_fragment ->
        fail(s, %Error{code: :fragment_too_large})

      true ->
        # Binary append copies the fragment: no per-fragment bookkeeping, no retained parents.
        buffer = <<s.buffer::binary, fragment::binary>>
        {[], %{s | buffer: buffer, filling?: byte_size(buffer) < 2 * s.max}}
    end
  end

  defp emit(s) do
    size = byte_size(s.buffer)
    window = binary_part(s.buffer, 0, min(s.max, size))

    case s.cut.(window) do
      {fingerprint, length} when is_integer(length) and length > 0 and length <= byte_size(window) ->
        rest = binary_part(s.buffer, length, size - length)
        chunk = {s.offset, :binary.copy(binary_part(window, 0, length)), fingerprint}
        {[chunk], %{s | buffer: rest, offset: s.offset + length, filling?: size - length < s.max}}

      _ ->
        fail(s, %Error{code: :native_error})
    end
  catch
    kind, reason -> {:halt, %{s | failure: {kind, reason, __STACKTRACE__}}}
  end

  # Raising from step/1 would make Stream.resource clean up the previous state; defer to close/1.
  defp fail(s, error) do
    stack = self() |> Process.info(:current_stacktrace) |> elem(1)
    {:halt, %{s | failure: {:error, error, stack}}}
  end

  defp close(s) do
    if s.started? and s.next, do: s.next.({:halt, :none})

    case s.failure do
      nil -> :ok
      {kind, reason, stack} -> :erlang.raise(kind, reason, stack)
    end
  end
end
