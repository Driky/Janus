defmodule Bot.Test.Interactions do
  @moduledoc """
  Interactions as Nostrum hands them to consumers, for the tests that feed
  the consumer or a router a click, a form submission or a slash command.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  import ExUnit.Assertions
  import ExUnit.CaptureLog

  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventListPage
  alias Bot.Discord.Infrastructure.CommandInvocation
  alias Bot.Discord.Infrastructure.EventListMessage
  alias Nostrum.Struct.ApplicationCommandInteractionData
  alias Nostrum.Struct.ApplicationCommandInteractionDataOption
  alias Nostrum.Struct.Guild
  alias Nostrum.Struct.Guild.Member
  alias Nostrum.Struct.Guild.Role
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.Message
  alias Nostrum.Struct.Message.Component
  alias Nostrum.Struct.User

  # Discord's interaction types for a slash command and for a click on a
  # message component, the data type of a slash command, and the component
  # type of a button and of a string select.
  @application_command 2
  @slash_command 1
  @message_component 3
  @button 2
  @string_select 3
  @modal_submit 5
  @application_command_autocomplete 4
  @string_option 3
  @subcommand_group 2
  @action_row 1
  @text_input 4
  @label 18
  @checkbox_group 22

  @guild_id 1_100_000_000_000_000_001
  @user_id 80_351_110_224_678_912
  @owner_id 1_500_000_000_000_000_001

  # The line logged when an interaction handler crashes, whatever the
  # interaction: a click, a form submission or a slash command (see
  # Bot.Discord.Infrastructure.InteractionHandling).
  @handler_crash ~r/The handler of the .+ crashed/

  @doc """
  A click on a button whose custom ID is `custom_id`: a message component
  interaction (type 3) on a button (component type 2), by the member Ada. The custom ID is all
  the click says about the button, as after a restart.
  """
  def button_interaction(custom_id) do
    %Interaction{
      id: 1_300_000_000_000_000_002,
      application_id: 1_200_000_000_000_000_001,
      type: @message_component,
      token: "button-interaction-token",
      guild_id: @guild_id,
      data: %ApplicationCommandInteractionData{custom_id: custom_id, component_type: @button},
      member: member(),
      user: %User{id: @user_id, username: "ada", global_name: "Ada"}
    }
  end

  @doc """
  A pick in a dropdown whose custom ID is `custom_id`: a message
  component interaction (type 3) on a string select (component type 3),
  by the member Ada, with the values of the options she picked, `values`.
  The custom ID and the values are all the pick says about the dropdown,
  as after a restart. The message it came from is the event list
  (`event_list_message/0`).
  """
  def select_interaction(custom_id, values) do
    %Interaction{
      id: 1_300_000_000_000_000_012,
      application_id: 1_200_000_000_000_000_001,
      type: @message_component,
      token: "select-interaction-token",
      guild_id: @guild_id,
      data: %ApplicationCommandInteractionData{
        custom_id: custom_id,
        component_type: @string_select,
        values: values
      },
      message: event_list_message(),
      member: member(),
      user: %User{id: @user_id, username: "ada", global_name: "Ada"}
    }
  end

  @doc """
  The message `edit` draws, as Discord hands it back in an interaction on
  it: as JSON, every embed given the type Discord gives an embed a bot
  sends (`rich`), decoded with string keys, then turned into Nostrum's
  structs as its gateway does (`Nostrum.Util.safe_atom_map/1`, then
  `Nostrum.Struct.Message.to_struct/1`), every field Discord left out
  nil.
  """
  def as_handed_back(edit) do
    edit
    |> Map.update!(:embeds, fn embeds -> Enum.map(embeds, &Map.put(&1, :type, "rich")) end)
    |> JSON.encode!()
    |> JSON.decode!()
    |> Nostrum.Util.safe_atom_map()
    |> Message.to_struct()
  end

  @doc """
  The event list as Discord hands it back with a pick in its dropdown
  (`as_handed_back/1`): the list the bot draws (`event_list_edit/0`).
  """
  def event_list_message, do: as_handed_back(event_list_edit())

  @doc """
  The event list as the bot draws it, a page of one event paged to, with
  events beyond it both ways: an embed of the event, the dropdown in an
  action row, then Newer, Older and Refresh in another.
  """
  def event_list_edit do
    page = %EventListPage{
      entries: [
        %EventListEntry{
          event_id: "0193f1a2-7b3c-7def-8123-456789abcdef",
          title: "Picnic by the lake",
          status: "scheduled",
          mode: :fixed_date,
          schedule: nil,
          participation_status: nil
        }
      ],
      has_older: true,
      has_newer: true
    }

    page |> EventList.card(:paged) |> EventListMessage.edit()
  end

  @doc """
  A submission of a form of Labels whose custom ID is `custom_id`: a
  modal submit interaction (type 5) by the member Ada, with what she
  typed in each of its text inputs, `typed` by their custom IDs, and the
  values of the boxes she checked in each of its checkbox groups,
  `picked` by theirs, each component in a Label of its own (component
  type 18), as Discord hands them back and Nostrum decodes them.
  """
  def label_modal_submit_interaction(custom_id, typed, picked) do
    text_inputs =
      for {field_id, value} <- typed,
          do: %{"type" => @text_input, "custom_id" => field_id, "value" => value}

    checkbox_groups =
      for {field_id, values} <- picked,
          do: %{"type" => @checkbox_group, "custom_id" => field_id, "values" => values}

    labels =
      for component <- text_inputs ++ checkbox_groups,
          do: %{"type" => @label, "component" => component}

    # Decoded by Nostrum from what Discord sends, so the components are
    # the structs a consumer gets, whatever Nostrum makes of a Label.
    data =
      ApplicationCommandInteractionData.to_struct(%{
        "custom_id" => custom_id,
        "components" => labels
      })

    %{modal_submit_interaction(custom_id) | data: data}
  end

  @doc """
  A form's submission whose custom ID is `custom_id`: a modal submit
  interaction (type 5) by the member Ada, with what she typed in each of
  its text inputs, `fields` by their custom IDs, each in an action row of
  its own, as Discord hands them back.
  """
  def modal_submit_interaction(custom_id, fields \\ %{}) do
    rows =
      for {field_id, value} <- fields do
        %Component{
          type: @action_row,
          components: [%Component{type: @text_input, custom_id: field_id, value: value}]
        }
      end

    %Interaction{
      id: 1_300_000_000_000_000_006,
      application_id: 1_200_000_000_000_000_001,
      type: @modal_submit,
      token: "modal-submit-interaction-token",
      guild_id: @guild_id,
      data: %ApplicationCommandInteractionData{custom_id: custom_id, components: rows},
      member: member(),
      user: %User{id: @user_id, username: "ada", global_name: "Ada"}
    }
  end

  @doc """
  A slash command named `name`, as Ada runs it in the guild: an
  application command interaction (type 2) for a slash command (data type
  1), with no option.
  """
  def command_interaction(name) do
    %Interaction{
      id: 1_300_000_000_000_000_004,
      application_id: 1_200_000_000_000_000_001,
      type: @application_command,
      token: "command-interaction-token",
      guild_id: @guild_id,
      data: %ApplicationCommandInteractionData{name: name, type: @slash_command},
      member: member(),
      user: %User{id: @user_id, username: "ada", global_name: "Ada"}
    }
  end

  @doc """
  The subcommand `subcommand` of the slash command `name`, as Ada runs it
  in the guild, such as `/event new`: a slash command whose one option is
  the subcommand (option type 1), with the string options (option type 3)
  she gave it, `options` as `{name, value}` pairs, none by default.
  """
  def subcommand_interaction(name, subcommand, options \\ []) do
    interaction = command_interaction(name)

    option = %ApplicationCommandInteractionDataOption{
      name: subcommand,
      type: CommandInvocation.subcommand_type(),
      options: string_options(options)
    }

    %{interaction | data: %{interaction.data | options: [option]}}
  end

  # The string options a member gave a subcommand, as {name, value} pairs,
  # or nil for none, as Discord leaves them out.
  defp string_options([]), do: nil

  defp string_options(options) do
    for {name, value} <- options,
        do: %ApplicationCommandInteractionDataOption{
          name: name,
          type: @string_option,
          value: value
        }
  end

  @doc """
  What Discord sends as Ada types `typed` in the string option `option` of
  the subcommand `subcommand` of the slash command `name`, in the guild,
  such as the event's name in `/event view`; see `autocomplete_at/4`.
  """
  def autocomplete_interaction(name, subcommand, option, typed),
    do: autocomplete_at(name, [subcommand], option, typed)

  @doc """
  What Discord sends as Ada types `typed` in the string option `option` of
  the slash command `name`, in the guild, at `path`: `[]` for an option of
  the command itself, `[subcommand]` for one of a subcommand, `[group,
  subcommand]` for one of a subcommand in a group. An application command
  autocomplete interaction (type 4), each level the one option of the
  level above, holding the option she types in, focused, with what she
  typed so far.
  """
  def autocomplete_at(name, path, option, typed) do
    interaction = command_interaction(name)

    typed_option = %ApplicationCommandInteractionDataOption{
      name: option,
      type: @string_option,
      value: typed,
      focused: true
    }

    %{
      interaction
      | id: 1_300_000_000_000_000_008,
        type: @application_command_autocomplete,
        token: "autocomplete-interaction-token",
        data: %{interaction.data | options: [nested(path, typed_option)]}
    }
  end

  # The last name of a path is a subcommand (option type 1), any before it
  # a subcommand group (option type 2).
  defp nested([], option), do: option

  defp nested([subcommand], option),
    do: %ApplicationCommandInteractionDataOption{
      name: subcommand,
      type: CommandInvocation.subcommand_type(),
      options: [option]
    }

  defp nested([group | path], option),
    do: %ApplicationCommandInteractionDataOption{
      name: group,
      type: @subcommand_group,
      options: [nested(path, option)]
    }

  @doc """
  Every option a command's definition `options` marks for autocomplete,
  as `{path, option}`, the path as `autocomplete_at/4` takes it: the
  command's own options, its subcommands' and those of the subcommands in
  its groups.
  """
  def autocomplete_options(options, path \\ []) do
    Enum.flat_map(options, fn
      %{type: type, name: name, options: nested} when type in [1, @subcommand_group] ->
        autocomplete_options(nested, path ++ [name])

      %{name: name, autocomplete: true} ->
        [{path, name}]

      _option ->
        []
    end)
  end

  @doc """
  The member Ada as Discord sends her with an interaction in the guild,
  holding no role but @everyone, which every member holds.
  """
  def member, do: %Member{user_id: @user_id, roles: []}

  @doc """
  Has the Discord API mock's guild cache hold the guild, where Ada holds no
  admin rights: she does not own it and @everyone grants no permission. The
  tests about something else read the acting member's rights from it.
  """
  def stub_guild_without_admin_rights do
    guild = %Guild{
      id: @guild_id,
      owner_id: @owner_id,
      roles: %{@guild_id => %Role{id: @guild_id, permissions: 0}}
    }

    Mox.stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:ok, guild} end)
    :ok
  end

  @doc """
  Has the Discord API mock's guild cache hold the guild, which Ada owns,
  so she holds admin rights there: the tests that need a Discord server
  admin read them from it.
  """
  def stub_guild_owned_by_member do
    guild = %Guild{
      id: @guild_id,
      owner_id: @user_id,
      roles: %{@guild_id => %Role{id: @guild_id, permissions: 0}}
    }

    Mox.stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:ok, guild} end)
    :ok
  end

  @doc """
  Runs `handing`, which hands an interaction (a button click, a form
  submission or a slash command) to the consumer or a router, and returns
  what it logged, failing if an interaction handler crashed. The
  interaction handling catches whatever a handler raises, a mock's
  unexpected call or unmatched arguments included, so a mistake made
  inside a handler would otherwise pass unseen. A mock reached through a
  handler therefore sends what it gets to the test process, which asserts
  on it there. A log capture takes every process's lines, so a test
  module that uses it is not async.
  """
  def capture_interaction_log(handing) do
    {_ended, log} = with_interaction_log(handing)
    log
  end

  @doc """
  Runs `handing` as `capture_interaction_log/1` does, and returns what it
  returned, such as how the interaction ended, with what it logged.
  """
  def with_interaction_log(handing) do
    {ended, log} = with_log(handing)
    refute log =~ @handler_crash, "An interaction handler crashed:\n#{log}"
    {ended, log}
  end
end
