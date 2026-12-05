# Warnings Dialyzer reports that no hand edit can fix. Read by `mix dialyzer`
# (the `ignore_warnings` setting in mix.exs).
[
  # oapi_generator gives every schema module's __fields__/1 the spec
  # `(atom) :: keyword`, and the client's renderer its __required__/1 the
  # spec `(atom) :: [atom]`, both wider than what each clause returns, which
  # the :underspecs flag reports. The schemas in test/support copy that shape.
  ~r/contract_supertype Type specification for __(fields|required)__ is a supertype of the success typing/
]
