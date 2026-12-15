defmodule Bot.Discord.Infrastructure.DatesTabMessage do
  @moduledoc """
  The Dates tab of the personal event view (`Bot.Discord.Domain.DatesTab`)
  as the edit of a private reply: an embed, whose field values Discord
  renders timestamp markup in, then, while the poll takes votes, the
  dropdown the viewer votes from, a string select (component type 3) in an
  action row of its own, any number of its options picked, none
  included, then the tab's buttons in another
  (`Bot.Discord.Infrastructure.ButtonRow`). The Overview tab's Dates, the
  tab's Refresh and a vote all draw it through this one edit.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Infrastructure.ButtonRow

  @action_row 1
  @string_select 3

  @doc "The edit that shows `tab`, replacing whatever the reply held."
  @spec edit(DatesTab.t()) :: map()
  def edit(tab) do
    %{
      content: "",
      embeds: [
        %{
          title: tab.title,
          fields: Enum.map(tab.fields, &%{name: &1.name, value: &1.value}),
          footer: %{text: tab.footer}
        }
      ],
      components: picker(tab.picker) ++ ButtonRow.components(tab.controls)
    }
  end

  defp picker(nil = _no_vote), do: []

  defp picker(picker) do
    [
      %{
        type: @action_row,
        components: [
          %{
            type: @string_select,
            custom_id: ButtonId.encode(picker.button_id),
            placeholder: picker.placeholder,
            min_values: 0,
            max_values: picker.max_values,
            options: picker.options
          }
        ]
      }
    ]
  end
end
