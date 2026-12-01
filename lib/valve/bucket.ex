defmodule Valve.Bucket do
  @moduledoc """
  A single token bucket, isolated in its own process.

  Tokens refill lazily: every call converts elapsed monotonic time into
  tokens, so no timer fires per request. A bucket stops itself after
  `:ttl_ms` without activity once it has refilled to capacity, which keeps
  the dynamic supervisor bounded.

  The process is a transient child: a crash restarts it full, a normal stop
  removes it and its registry entry.
  """

  use GenServer

  @default_capacity 10
  @default_interval_ms 1_000
  @default_ttl_ms 300_000
  @default_timeout 5_000

  @typedoc "Bucket configuration; capacity doubles as the maximum burst."
  @type config :: %{
          capacity: pos_integer(),
          interval_ms: pos_integer(),
          ttl_ms: pos_integer()
        }

  @doc false
  def child_spec(opts) do
    %{
      id: {__MODULE__, Keyword.fetch!(opts, :key)},
      start: {__MODULE__, :start_link, [opts]},
      restart: :transient,
      shutdown: 5_000
    }
  end

  def start_link(opts) do
    key = Keyword.fetch!(opts, :key)
    GenServer.start_link(__MODULE__, opts, name: via(key))
  end

  @doc false
  def via(key), do: {:via, Registry, {Valve.Registry, key}}

  @doc """
  Takes `tokens` from the bucket.

  Returns `{:ok, remaining}` when the take fits, `{:error, :rate_limited,
  retry_after_ms}` when it does not, and `{:error, :too_many_tokens}` when
  `tokens` exceeds the configured capacity.
  """
  @spec take(pid(), pos_integer(), non_neg_integer()) ::
          {:ok, non_neg_integer()}
          | {:error, :rate_limited, non_neg_integer()}
          | {:error, :too_many_tokens}
  def take(pid, tokens, timeout \\ @default_timeout) do
    GenServer.call(pid, {:take, tokens}, timeout)
  end

  @impl true
  def init(opts) do
    config = %{
      capacity: Keyword.get(opts, :capacity, @default_capacity),
      interval_ms: Keyword.get(opts, :interval_ms, @default_interval_ms),
      ttl_ms: Keyword.get(opts, :ttl_ms, @default_ttl_ms)
    }

    state = Map.merge(config, %{tokens: config.capacity, filled_at: now(), timer: nil})

    {:ok, arm_timer(state)}
  end

  @impl true
  def handle_call({:take, tokens}, _from, %{capacity: capacity} = state)
      when tokens > capacity do
    {:reply, {:error, :too_many_tokens}, state}
  end

  def handle_call({:take, tokens}, _from, state) do
    state = refill(state)

    if state.tokens >= tokens do
      remaining = trunc(state.tokens - tokens)
      {:reply, {:ok, remaining}, arm_timer(%{state | tokens: state.tokens - tokens})}
    else
      {:reply, {:error, :rate_limited, wait_ms(tokens - state.tokens, state)}, arm_timer(state)}
    end
  end

  @impl true
  def handle_info(:expire, state) do
    state = %{refill(state) | timer: nil}

    if state.tokens >= state.capacity do
      {:stop, :normal, state}
    else
      {:noreply, arm_timer(state)}
    end
  end

  defp refill(state) do
    now = now()
    gained = (now - state.filled_at) * state.capacity / state.interval_ms

    %{state | tokens: min(state.capacity, state.tokens + gained), filled_at: now}
  end

  defp wait_ms(missing, state), do: ceil(missing * state.interval_ms / state.capacity)

  defp arm_timer(%{timer: nil} = state) do
    %{state | timer: Process.send_after(self(), :expire, state.ttl_ms)}
  end

  defp arm_timer(%{timer: timer} = state) do
    Process.cancel_timer(timer)
    %{state | timer: Process.send_after(self(), :expire, state.ttl_ms)}
  end

  defp now, do: System.monotonic_time(:millisecond)
end
