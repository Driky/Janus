defmodule Server.Identity.Application.ResolveDiscordPerson do
  @moduledoc """
  Resolves the Person behind a Discord account, registering one on first
  sight: a member's first interaction with the bot gives them a Person, so
  their history belongs to them, not to a Discord ID.

  A Person already linked to the account comes back unchanged: the display
  name given is used only to register a new one.

  It also says who acts and where: the actor, acting in the Discord server
  the input names, with the admin rights Discord states there for this
  interaction, or outside any server when it names none, and the roles the
  role check (`Server.Identity.Domain.RoleCheck`) gives that actor. Nothing
  about admin rights is stored.

  It stops at the first field that breaks a rule and names that one only:
  the Discord user ID, then the Discord server, then, for a new member,
  the display name. An input that breaks several rules is refused for the
  next one once the first is put right. The web layer's spec cast lists
  every field it refuses at once; only the rules the spec cannot say, such
  as a display name that is only whitespace, come one at a time.
  """

  alias Server.Identity.Domain.Actor
  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.RoleCheck

  @server_rule "a Discord server is given as a map of its ID and the admin rights there"
  @administrator_rule "admin rights in a Discord server are true or false"

  @typedoc """
  The Discord server a member acts in, and whether Discord grants them
  admin rights there.
  """
  @type server :: %{discord_server_id: String.t(), administrator: boolean()}

  @typedoc "No `server`, or a nil one, means the member acts outside any server."
  @type input :: %{
          required(:discord_user_id) => String.t(),
          required(:display_name) => String.t(),
          optional(:server) => server() | nil
        }

  @type result :: %{
          person: Person.t(),
          created?: boolean(),
          actor: Actor.t(),
          roles: [RoleCheck.server_role()]
        }

  @typedoc """
  Which field of the input broke a rule, as the path of keys to it, and the
  rule.
  """
  @type error :: {:invalid, field_path :: [atom(), ...], message :: String.t()}

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`.
  """
  @spec run(module(), input()) :: {:ok, result()} | {:error, error()}
  def run(persons, %{discord_user_id: discord_user_id, display_name: display_name} = input) do
    with {:ok, user_id} <- valid([:discord_user_id], DiscordUserId.new(discord_user_id)),
         {:ok, acting_in} <- acting_in(Map.get(input, :server)),
         {:ok, resolved} <- find_or_register(persons, user_id, display_name) do
      actor = actor(resolved.person, acting_in)
      {:ok, Map.merge(resolved, %{actor: actor, roles: RoleCheck.roles(actor)})}
    end
  end

  # The Discord server the member acts in, checked before anything is
  # looked up or stored, with the admin rights Discord states there.
  defp acting_in(nil), do: {:ok, nil}

  defp acting_in(%{} = server) do
    server_id = Map.get(server, :discord_server_id)

    with {:ok, discord_server_id} <-
           valid([:server, :discord_server_id], DiscordServerId.new(server_id)),
         {:ok, administrator?} <- administrator(Map.get(server, :administrator)),
         do: {:ok, {discord_server_id, administrator?}}
  end

  defp acting_in(_server), do: {:error, {:invalid, [:server], @server_rule}}

  # Discord either grants admin rights or does not: nothing else stands
  # for either.
  defp administrator(administrator?) when is_boolean(administrator?), do: {:ok, administrator?}

  defp administrator(_administrator?),
    do: {:error, {:invalid, [:server, :administrator], @administrator_rule}}

  defp find_or_register(persons, user_id, display_name) do
    case persons.find_by_discord_user_id(user_id) do
      {:ok, person} -> {:ok, %{person: person, created?: false}}
      {:error, :not_found} -> register(persons, user_id, display_name)
    end
  end

  defp actor(%Person{id: person_id}, nil), do: Actor.outside_server(person_id)

  defp actor(%Person{id: person_id}, {discord_server_id, administrator?}),
    do: Actor.in_server(person_id, discord_server_id, administrator?)

  defp valid(_field_path, {:ok, value}), do: {:ok, value}

  defp valid(field_path, {:error, {:invalid, message}}),
    do: {:error, {:invalid, field_path, message}}

  # The display name is checked only here: a returning member's Person
  # comes back whatever name they send today.
  defp register(persons, user_id, display_name) do
    with {:ok, display_name} <- valid([:display_name], DisplayName.new(display_name)) do
      {:ok, person} = Person.new(persons.next_id(), display_name, [DiscordAccount.new(user_id)])
      add(persons, person, user_id)
    end
  end

  # The unique Discord account decides a race between two first
  # interactions: the Person stored first wins, and the other call returns
  # it, as if it had found it.
  defp add(persons, person, user_id) do
    case persons.add(person) do
      :ok ->
        {:ok, %{person: person, created?: true}}

      # The winner cannot be gone by the time of this read: nothing deletes
      # a Person or unlinks a Discord account. Should something ever do so,
      # this match must handle :not_found instead of crashing.
      {:error, :discord_account_taken} ->
        {:ok, winner} = persons.find_by_discord_user_id(user_id)
        {:ok, %{person: winner, created?: false}}
    end
  end
end
