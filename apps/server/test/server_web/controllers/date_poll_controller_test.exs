defmodule ServerWeb.DatePollControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias OpenApiSpex.Reference
  alias ServerWeb.ApiSpec

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f"
  # The date poll's operations are in the contract before the stories that
  # build them: until then each answers that it is not built yet, which a
  # client can tell from every answer the built operation will give.
  @not_built_body %{"errors" => %{"detail" => "This operation is not built yet."}}

  describe "getDatePoll" do
    @operation_id "getDatePoll"

    for {label, query} <- [{"a Person", %{"acting_person_id" => @person_id}}, {"no Person", %{}}] do
      test "GET /api/events/:event_id/date-poll, not built yet, answers #{label} the 501 the API spec describes",
           %{conn: conn} do
        conn = get(conn, ~p"/api/events/#{@event_id}/date-poll", unquote(Macro.escape(query)))

        assert json_response(conn, 501) == @not_built_body
        assert_operation_response(conn, @operation_id)
      end
    end

    test "answers the event's current poll as the DatePoll schema describes it" do
      expected_ref = "#/components/schemas/DatePoll"

      assert response_schema_ref(@operation_id, 200) == expected_ref
    end

    # The 404 of an event with no poll is not the 404 of an event the reader
    # may not see, nor that of a server older than the operation: the reason
    # tells them apart.
    test "tells an event with no poll from an event the reader may not see by its 404's reason" do
      expected_reasons = ["event_not_found", "no_poll"]

      assert error_reasons(@operation_id, 404) == expected_reasons
    end
  end

  # The reference of the schema the spec gives the JSON body of `status` in
  # the operation.
  defp response_schema_ref(operation_id, status) do
    %Reference{"$ref": ref} =
      operation(operation_id).responses[status].content["application/json"].schema

    ref
  end

  # The machine-readable reasons the spec lists for `status` in the operation.
  defp error_reasons(operation_id, status) do
    spec = ApiSpec.spec()
    "#/components/schemas/" <> title = response_schema_ref(operation_id, status)

    spec.components.schemas[title].properties.errors.properties.reason.enum
  end

  defp operation(operation_id) do
    [operation] =
      for {_path, item} <- ApiSpec.spec().paths,
          {_method, %OpenApiSpex.Operation{operationId: ^operation_id} = operation} <-
            Map.from_struct(item),
          do: operation

    operation
  end
end
