# valve-ex

Per-key token bucket rate limiting for Elixir.

Each key (tenant, API token, remote IP) gets its own bucket process under a
`DynamicSupervisor`, so limits are independent and a busy key cannot slow down
a quiet one. Buckets refill lazily from monotonic time: there is no timer tick
per request, and an idle bucket costs one process and a small state map until
it expires.

## Install

No runtime dependencies. Add the path or git dep to `mix.exs`:

```elixir
defp deps do
  [
    {:valve, git: "https://github.com/o93kdja3t7/valve-ex.git", tag: "v0.1.0"}
  ]
end
```

The application starts `Valve.Supervisor` itself; nothing else to start.

## Usage

```elixir
# 10 requests per second, burst of 10, buckets expire after 5 minutes idle.
case Valve.take("tenant:42", capacity: 10, interval_ms: 1_000) do
  {:ok, remaining} ->
    handle_request()
    remaining

  {:error, :rate_limited, retry_after_ms} ->
    {:retry_later, retry_after_ms}

  {:error, :too_many_tokens} ->
    :cost_exceeds_burst
end

# Weighted takes share the same budget.
Valve.take("tenant:42", tokens: 5, capacity: 10, interval_ms: 1_000)

# Explicit cleanup instead of waiting for the TTL.
Valve.stop("tenant:42")
```

Options are read on first use of a key. Later calls with different options do
not reconfigure a running bucket; `Valve.stop/1` first if you need that.

## Supervision strategy

```
Valve.Supervisor (one_for_one)
├── Registry (unique keys -> bucket pid)
└── DynamicSupervisor (one_for_one, buckets are :transient)
```

Buckets are transient children: a crash restarts the bucket with a full burst
budget, an intentional stop (TTL expiry or `Valve.stop/1`) removes it. The
registry entry disappears with the process, so the next `take/2` starts a
fresh bucket.

## Failure semantics

* `Registry` is unique per key, so two processes racing on the first `take/2`
  produce one bucket; the loser gets `{:error, :already_started}` internally
  and is handed the winner's pid.
* A bucket that is stopped or restarted starts full. Limit state is in memory
  only; there is no persistence across node restarts.
* `take/2` returns `{:error, :too_many_tokens}` when the requested weight
  exceeds `:capacity`, because such a take could never succeed.
* Calls time out after `:timeout` (default 5000 ms) and exit the caller; the
  bucket keeps its state.
* Buckets are pinned to the node that created them. Multi-node setups need a
  routing layer; this library does not provide one yet.

## Layout

```
lib/valve.ex            public API: take/2, bucket/1, stop/1
lib/valve/bucket.ex     GenServer holding one bucket, refill and expiry
lib/valve/supervisor.ex registry and dynamic supervisor wiring
```

## License

MIT, see [LICENSE](LICENSE).
