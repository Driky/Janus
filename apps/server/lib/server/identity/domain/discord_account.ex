defmodule Server.Identity.Domain.DiscordAccount do
  @moduledoc """
  A Discord account linked to a Person: one of the identities a Person
  signs in or acts with.
  """

  alias Server.Identity.Domain.DiscordUserId

  @enforce_keys [:user_id]
  defstruct [:user_id]

  @type t :: %__MODULE__{user_id: DiscordUserId.t()}

  @spec new(DiscordUserId.t()) :: t()
  def new(%DiscordUserId{} = user_id), do: %__MODULE__{user_id: user_id}
end
