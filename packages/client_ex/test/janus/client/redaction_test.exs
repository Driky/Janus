defmodule Janus.Client.RedactionTest do
  use ExUnit.Case, async: true

  alias Janus.Client.Redaction

  # A `:request_crashed` error's details are text that Exception.format/3 or
  # Exception.format_exit/1 builds by inspecting the terms it prints, and
  # inspect escapes the `"` and `\` the token shape rule allows. No current
  # path puts the token there (Req redacts it when it inspects the request),
  # so this covers a crash report that would.
  test "replaces an inspected, escaped copy of the token in a crash report" do
    api_token = ~S(sentinel-api"token\0123456789abcdef)
    escaped_token = ~S(sentinel-api\"token\\0123456789abcdef)
    exit_reason = {:request_failed, api_token}

    crash_report = Exception.format_exit(exit_reason)

    refute Redaction.redact(crash_report, api_token) =~ escaped_token
  end

  # The details may hold a map, such as a header map, keyed by the token. No
  # current path does (Req redacts the token when it inspects the request),
  # so this covers one that would.
  test "replaces the token in a plain map's keys" do
    api_token = "sentinel-api-token-0123456789abcdef"
    details = %{api_token => :refused}
    expected_details = %{"[REDACTED]" => :refused}

    assert Redaction.redact(details, api_token) == expected_details
  end
end
