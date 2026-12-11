defmodule Bot.Discord.Infrastructure.DiscordAccountOnly do
  @moduledoc """
  What the follow reads of `getPersonDiscordAccount`'s answer: the
  Person's Discord account alone, `discord_user_id`, nullable, as a schema
  of the generated client's decoder (`__fields__/1` and `__required__/1`,
  see `Janus.Client.Decoder`), and a transport for the generated client
  (its `:client` option) that decodes the operation's `200` into it
  rather than into `Janus.Client.PersonDiscordAccount`, sending the
  request through `Janus.Client.Client` as it would.

  The follow needs no display name, which a server older than the
  withdrawal notice does not send and the generated schema requires: read
  through this, the follow works against such a server as it did before
  the notice existed. The notice's read of the name keeps the generated
  schema.
  """

  alias Janus.Client.Client

  @type t :: %__MODULE__{discord_user_id: String.t() | nil}

  defstruct [:discord_user_id]

  @doc false
  @spec __fields__(:t) :: [discord_user_id: {:union, [:string | :null]}]
  def __fields__(:t), do: [discord_user_id: {:union, [:string, :null]}]

  @doc false
  @spec __required__(:t) :: [:discord_user_id, ...]
  def __required__(:t), do: [:discord_user_id]

  @doc """
  Sends `request`, a generated operation's, through `Janus.Client.Client`,
  its `200` decoded as this schema.
  """
  @spec request(%{required(:response) => [tuple()], optional(atom()) => term()}) ::
          {:ok, term()} | {:error, Janus.Client.Error.t()}
  def request(%{response: responses} = request) do
    narrowed = List.keyreplace(responses, 200, 0, {200, {__MODULE__, :t}})
    Client.request(%{request | response: narrowed})
  end
end
