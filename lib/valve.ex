defmodule Valve do
  @moduledoc """
  Per-key token bucket rate limiting.

  Every key gets its own bucket process under `Valve.BucketSupervisor`, so
  keys never contend on a shared lock and a slow bucket cannot delay another
  key. Buckets start on first use and stop themselves after `:ttl_ms` idle.

  A bucket is created full, so the first call of a key always succeeds while
  the budget lasts.

  ## Options

    * `:capacity` - burst size; also the maximum number of stored tokens
      (default `10`)
    * `:interval_ms` - window over which `:capacity` tokens refill
      (default `1_000`)
    * `:ttl_ms` - idle time after which the bucket process exits
      (default `300_000`)
    * `:timeout` - call timeout in milliseconds (default `5_000`)

  Options apply when the bucket is started. Calling a key that is already
  running ignores new options; `stop/1` first to change them.
  """

  alias Valve.Bucket

  @default_timeout 5_000

  @doc """
  Takes `tokens` (default `1`) from the bucket for `key`.

  Returns `{:ok, remaining}` when the take fits, `{:error, :rate_limited,
  retry_after_ms}` when the bucket needs time to refill, and
  `{:error, :too_many_tokens}` when `tokens` exceeds `:capacity`.
  """
  @spec take(term(), keyword()) ::
          {:ok, non_neg_integer()}
          | {:error, :rate_limited, non_neg_integer()}
          | {:error, :too_many_tokens}
          | {:error, term()}
  def take(key, opts \\ []) do
    with {:ok, pid} <- ensure_bucket(key, opts) do
      Bucket.take(pid, Keyword.get(opts, :tokens, 1), Keyword.get(opts, :timeout, @default_timeout))
    end
  end

  @doc "Returns the pid of the bucket for `key` if one is running."
  @spec bucket(term()) :: {:ok, pid()} | {:error, :not_started}
  def bucket(key) do
    case Registry.lookup(Valve.Registry, key) do
      [{pid, _value}] -> {:ok, pid}
      [] -> {:error, :not_started}
    end
  end

  @doc "Stops the bucket for `key`, releasing its budget and registry entry."
  @spec stop(term()) :: :ok | {:error, :not_started | :not_found}
  def stop(key) do
    with {:ok, pid} <- bucket(key) do
      DynamicSupervisor.terminate_child(Valve.BucketSupervisor, pid)
    end
  end

  defp ensure_bucket(key, opts) do
    case bucket(key) do
      {:ok, pid} ->
        {:ok, pid}

      {:error, :not_started} ->
        config = Keyword.take(opts, [:capacity, :interval_ms, :ttl_ms])
        child = {Bucket, [key: key] ++ config}

        case DynamicSupervisor.start_child(Valve.BucketSupervisor, child) do
          {:ok, pid} -> {:ok, pid}
          {:error, {:already_started, pid}} -> {:ok, pid}
          {:error, reason} -> {:error, reason}
        end
    end
  end
end
