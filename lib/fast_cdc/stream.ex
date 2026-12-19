defmodule FastCDC.Stream do
  @moduledoc false
  # Lazy cursor over an enumerable of binaries (PRD 7.3).
  #
  # Each Stream.resource step makes at most one upstream pull or one cut, so cleanup never sees a stale
  # continuation. Failures are stored and re-raised from the cleanup callback for the same reason.
  # Unread bytes live in one appended binary, filled from below max_size up to 2 * max_size.

  alias FastCDC.{Cutter, Error}

  def run(source, config) do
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
          config: config
        }
      end,
      &step/1,
      &close/1
    )
  end

  defp step(%{eof?: false, filling?: true} = state), do: pull(state)
  defp step(%{eof?: true, buffer: ""} = state), do: {:halt, state}
  defp step(state), do: emit(state)

  defp pull(state) do
    case state.next.({:cont, :none}) do
      {:suspended, {:element, element}, next} ->
        append(%{state | next: next, started?: true}, element)

      {:suspended, :none, next} ->
        {[], %{state | next: next, started?: true}}

      # Some sources (Stream.take) hand over the last element together with done or halted.
      {tag, {:element, element}} when tag in [:done, :halted] ->
        append(%{state | next: nil, eof?: true}, element)

      {tag, :none} when tag in [:done, :halted] ->
        {[], %{state | next: nil, eof?: true}}
    end
  catch
    # The source raised: it has cleaned up itself, so its continuation is dead.
    kind, reason -> {:halt, %{state | next: nil, failure: {kind, reason, __STACKTRACE__}}}
  end

  defp append(%{config: config} = state, fragment) do
    cond do
      not is_binary(fragment) ->
        fail(state, %Error{code: :invalid_fragment})

      byte_size(fragment) > config.max_fragment_bytes ->
        fail(state, %Error{
          code: :fragment_too_large,
          details: %{size: byte_size(fragment), limit: config.max_fragment_bytes}
        })

      true ->
        # Appending copies the fragment: no per-fragment bookkeeping and no retained parents.
        buffer = <<state.buffer::binary, fragment::binary>>
        {[], %{state | buffer: buffer, filling?: byte_size(buffer) < 2 * config.profile.max_size}}
    end
  end

  defp emit(%{buffer: buffer, config: config} = state) do
    max = config.profile.max_size
    size = byte_size(buffer)
    window = binary_part(buffer, 0, min(max, size))

    case Cutter.cut(window, state.eof? and size <= max, state.offset, config) do
      {:ok, %{length: length} = chunk} ->
        {[chunk],
         %{
           state
           | buffer: binary_part(buffer, length, size - length),
             offset: state.offset + length,
             filling?: size - length < max
         }}

      {:error, error} ->
        fail(state, error)
    end
  end

  # Raising from step/1 would make Stream.resource clean up the previous state.
  defp fail(state, error) do
    # drop the Process.info frame
    {:current_stacktrace, [_ | stack]} = Process.info(self(), :current_stacktrace)
    {:halt, %{state | failure: {:error, error, stack}}}
  end

  defp close(state) do
    if state.started? and state.next, do: state.next.({:halt, :none})

    case state.failure do
      nil -> :ok
      {kind, reason, stack} -> :erlang.raise(kind, reason, stack)
    end
  end
end
