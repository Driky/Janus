defmodule Server.Identity.Domain.DiscordServerId do
  @moduledoc """
  The ID of a Discord server (a guild, in Discord's API): a snowflake held
  as its decimal string (see `Server.Identity.Domain.Snowflake` for the
  rule). A Discord server admin is Discord server admin of one Discord
  server, named by it.
  """

  alias Server.Identity.Domain.DomainError
  alias Server.Identity.Domain.Snowflake

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @doc """
  The rule as a regular expression in the form JSON Schema's `pattern`
  takes: `^` and `$` anchors, no flags. See `Snowflake.pattern/0`.
  """
  @spec pattern() :: String.t()
  def pattern, do: Snowflake.pattern()

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) do
    if Snowflake.valid?(value), do: {:ok, %__MODULE__{value: value}}, else: invalid()
  end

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
  def rule, do: "a Discord server ID is the decimal string of a 64-bit snowflake"

  defp invalid, do: {:error, {:invalid, rule()}}
end
