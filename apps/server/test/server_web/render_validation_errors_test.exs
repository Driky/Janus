defmodule ServerWeb.RenderValidationErrorsTest do
  use ServerWeb.ConnCase, async: true

  alias OpenApiSpex.Cast.Error
  alias ServerWeb.RenderValidationErrors

  # A schedule's oneOf that no member validates, as OpenApiSpex reports it
  # beside its member's own errors.
  @no_member_validates %Error{
    reason: :one_of,
    path: [:schedule],
    meta: %{
      message: "no schemas validate",
      failed_schemas: [~s{Schema(title: "DraftEventSchedule", type: :object)}],
      valid_schemas: []
    }
  }

  defp pointers(errors) do
    build_conn()
    |> RenderValidationErrors.call(errors)
    |> json_response(422)
    |> get_in(["errors", "fields"])
    |> Enum.map(& &1["pointer"])
  end

  # The member's error names the field the client must change; the oneOf
  # only sums it up.
  test "leaves out a oneOf no member validates when an error under it names the field" do
    nested = %Error{reason: :missing_field, name: :time_zone, path: [:schedule, :time_zone]}
    expected_pointers = ["/schedule/time_zone"]

    assert pointers([@no_member_validates, nested]) == expected_pointers
  end

  # With nothing under its path to name the field, the oneOf is the only
  # word the client gets.
  test "keeps a oneOf no member validates when no error lies under it" do
    elsewhere = %Error{reason: :missing_field, name: :title, path: [:title]}
    expected_pointers = ["/schedule", "/title"]

    assert pointers([@no_member_validates, elsewhere]) == expected_pointers
  end
end
