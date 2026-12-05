defmodule Server.Identity.Domain.DiscordUserId do
  @moduledoc """
  The ID of a Discord user: a snowflake, an unsigned 64-bit integer, held as
  its decimal string, the form it travels in (JavaScript cannot hold it as a
  number). Digits only, no leading zero, at most 2^64 - 1.

  `pattern/0` spells that rule as one regular expression, which the API
  spec checks requests with, and the database holds it too (a check
  constraint on `identity.discord_accounts`). `new/1` checks it by
  comparing numbers instead, so a test can hold the pattern against it.
  The three agree on every string but one kind: the pattern lets a valid ID
  followed by one final newline through (see `pattern/0`), which `new/1`
  then refuses, so the API answers it with the same 422.
  """

  alias Server.Identity.Domain.DomainError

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

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @doc """
  The rule as a regular expression in the form JSON Schema's `pattern`
  takes: `^` and `$` anchors, no flags.
  """
  # JSON Schema means `$` as in ECMA-262, the end of input, but
  # OpenApiSpex compiles the pattern with PCRE, where `$` also matches
  # before a final newline. So "80351110224678912\n" passes the API spec's
  # check, and new/1, which anchors with \z, refuses it: the client still
  # gets a 422 with the pointer /discord_user_id, from the domain instead.
  @spec pattern() :: String.t()
  def pattern, do: "^(?:#{@alternatives})$"

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) when is_binary(value) do
    if Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, value) and
         String.to_integer(value) <= String.to_integer(@max_snowflake) do
      {:ok, %__MODULE__{value: value}}
    else
      invalid()
    end
  end

  def new(_value), do: invalid()

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(String.t()) :: t()
  def new!(value) do
    case new(value) do
      {:ok, valid} -> valid
      {:error, reason} -> raise DomainError, reason
    end
  end

  @doc "The rule in words: the message a value that breaks it is refused with."
  @spec rule() :: String.t()
  def rule, do: "a Discord user ID is the decimal string of a 64-bit snowflake"

  defp invalid, do: {:error, {:invalid, rule()}}
end
