defmodule Server.DiscordIntegration.Domain.Snowflake do
  @moduledoc """
  The rule every Discord ID follows: a snowflake, an unsigned 64-bit
  integer, held as its decimal string, the form it travels in (JavaScript
  cannot hold it as a number). Digits only, no leading zero, at most
  2^64 - 1.

  The Identity context holds the same rule for Discord user IDs: contexts
  share no domain types, so each keeps its own copy of this small rule.

  `pattern/0` spells it as one regular expression, which the API spec
  checks requests with, and the database holds it too (check constraints
  on `discord_integration.server_settings`). `valid?/1` checks it by
  comparing numbers instead, so a test can hold the pattern against it.
  The three agree on every string but one kind: the pattern lets a valid
  ID followed by one final newline through (see `pattern/0`), which
  `valid?/1` then refuses, so the API answers it with the same 422.
  """

  @max_snowflake "18446744073709551615"

  # Shorter numbers are all small enough; a number as long as the largest
  # is small enough when, at the first digit where it differs, its digit is
  # lower. One alternative per such digit, plus the largest itself.
  @shorter "[1-9][0-9]{0,#{byte_size(@max_snowflake) - 2}}"

  @as_long (for {digit, position} <- Enum.with_index(String.to_charlist(@max_snowflake)),
                lowest = if(position == 0, do: ?1, else: ?0),
                digit > lowest do
              prefix = binary_part(@max_snowflake, 0, position)

              lower =
                if digit - 1 == lowest, do: <<lowest>>, else: "[#{<<lowest>>}-#{<<digit - 1>>}]"

              rest = byte_size(@max_snowflake) - position - 1
              tail = if rest > 0, do: "[0-9]{#{rest}}", else: ""
              prefix <> lower <> tail
            end)

  @alternatives Enum.join([@shorter | @as_long] ++ [@max_snowflake], "|")

  @doc """
  The rule as a regular expression in the form JSON Schema's `pattern`
  takes: `^` and `$` anchors, no flags.
  """
  # JSON Schema means `$` as in ECMA-262, the end of input, but
  # OpenApiSpex compiles the pattern with PCRE, where `$` also matches
  # before a final newline. So "80351110224678912\n" passes the API spec's
  # check, and valid?/1, which anchors with \z, refuses it: the client
  # still gets a 422 naming the field, from the domain instead.
  @spec pattern() :: String.t()
  def pattern, do: "^(?:#{@alternatives})$"

  @doc "Whether `value` is the decimal string of a snowflake."
  @spec valid?(term()) :: boolean()
  def valid?(value) when is_binary(value) do
    Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, value) and
      String.to_integer(value) <= String.to_integer(@max_snowflake)
  end

  def valid?(_value), do: false
end
