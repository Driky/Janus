defmodule Server.Identity.Domain.Person do
  @moduledoc """
  The Person aggregate: someone who takes part in events, independent of
  Discord. Their history belongs to their `PersonId`, never to a Discord ID,
  and they act through the identities linked to them.
  """

  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.PersonId

  @typedoc """
  An identity linked to a Person. A Discord account is the only kind yet;
  an email address and passkeys join this union later.
  """
  @type identity :: DiscordAccount.t()

  @enforce_keys [:id, :display_name, :identities]
  defstruct [:id, :display_name, :identities]

  @type t :: %__MODULE__{
          id: PersonId.t(),
          display_name: DisplayName.t(),
          identities: [identity()]
        }

  @spec new(PersonId.t(), DisplayName.t(), [identity()]) :: {:ok, t()}
  def new(%PersonId{} = id, %DisplayName{} = display_name, identities) when is_list(identities),
    do: {:ok, %__MODULE__{id: id, display_name: display_name, identities: identities}}
end
