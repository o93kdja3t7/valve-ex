ExUnit.start()

defmodule Valve.Plug.LimitTest do
  use ExUnit.Case, async: true

  import Plug.Test

  defp conn_from(ip) do
    conn(:get, "/")
    |> Map.put(:remote_ip, ip)
  end

  test "lets a client spend its whole burst and reports the remainder" do
    opts = Valve.Plug.Limit.init(capacity: 2, interval_ms: 60_000)

    first = Valve.Plug.Limit.call(conn_from({10, 0, 0, 1}), opts)
    second = Valve.Plug.Limit.call(conn_from({10, 0, 0, 1}), opts)

    refute first.halted
    assert get_resp_header(first, "x-ratelimit-remaining") == ["1"]
    assert get_resp_header(second, "x-ratelimit-remaining") == ["0"]
  end

  test "halts with 429 and retry-after once the burst is gone" do
    opts = Valve.Plug.Limit.init(capacity: 2, interval_ms: 60_000)
    ip = {10, 0, 0, 2}

    Valve.Plug.Limit.call(conn_from(ip), opts)
    Valve.Plug.Limit.call(conn_from(ip), opts)

    limited = Valve.Plug.Limit.call(conn_from(ip), opts)

    assert limited.halted
    assert limited.status == 429
    assert get_resp_header(limited, "retry-after") == ["30"]
  end

  test "custom key callback separates clients behind one address" do
    opts =
      Valve.Plug.Limit.init(
        capacity: 1,
        interval_ms: 60_000,
        key: fn conn -> {:header, get_req_header(conn, "x-tenant")} end
      )

    alpha = put_req_header(conn_from({10, 0, 0, 3}), "x-tenant", "alpha")
    beta = put_req_header(conn_from({10, 0, 0, 3}), "x-tenant", "beta")

    refute Valve.Plug.Limit.call(alpha, opts).halted
    assert Valve.Plug.Limit.call(alpha, opts).halted
    refute Valve.Plug.Limit.call(beta, opts).halted
  end
end
