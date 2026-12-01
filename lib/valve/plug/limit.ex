defmodule Valve.Plug.Limit do
  @moduledoc """
  Plug that charges one token per request and halts with `429` when a client
  runs out of budget.

  The default key is the peer IP, which is enough in front of a single node.
  Pass `:key` to charge a tenant or API token instead:

      plug Valve.Plug.Limit,
        capacity: 20,
        interval_ms: 60_000,
        key: &MyApp.ApiKeys.current/1

  `:key` receives the conn and must return a term. The remaining budget is
  exposed as `x-ratelimit-remaining`. The default `:on_limited` callback
  sends `429` with `retry-after`; provide your own to render JSON:

      on_limited: fn conn, retry_after -> MyApp.json_429(conn, retry_after) end

  Both callbacks must return the conn; `:on_limited` must also remark it as
  sent or halted.
  """

  @behaviour Plug

  import Plug.Conn

  @defaults [
    key: &__MODULE__.client_key/1,
    capacity: 20,
    interval_ms: 60_000,
    ttl_ms: 600_000,
    on_limited: &__MODULE__.send_429/2
  ]

  @impl Plug
  def init(opts) do
    opts = Keyword.merge(@defaults, opts)

    %{
      key: Keyword.fetch!(opts, :key),
      on_limited: Keyword.fetch!(opts, :on_limited),
      valve: Keyword.take(opts, [:capacity, :interval_ms, :ttl_ms])
    }
  end

  @impl Plug
  def call(conn, opts) do
    case Valve.take(opts.key.(conn), opts.valve) do
      {:ok, remaining} ->
        put_resp_header(conn, "x-ratelimit-remaining", Integer.to_string(remaining))

      {:error, :rate_limited, retry_after_ms} ->
        opts.on_limited.(conn, retry_after_ms)

      {:error, :too_many_tokens} ->
        opts.on_limited.(conn, 0)
    end
  end

  @doc "Default key: the peer address."
  def client_key(conn), do: {:ip, conn.remote_ip}

  @doc "Default limit response: `429` with a whole-second `retry-after`."
  def send_429(conn, retry_after_ms) do
    seconds = div(retry_after_ms + 999, 1_000)

    conn
    |> put_resp_header("retry-after", Integer.to_string(seconds))
    |> send_resp(429, "Too Many Requests")
    |> halt()
  end
end
