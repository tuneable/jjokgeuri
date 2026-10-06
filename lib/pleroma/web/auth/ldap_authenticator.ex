# Pleroma: A lightweight social networking server
# Copyright © 2017-2021 Pleroma Authors <https://pleroma.social/>
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Pleroma.Web.Auth.LDAPAuthenticator do
  alias Pleroma.User

  require Logger

  import Pleroma.Web.Auth.Helpers, only: [fetch_credentials: 1, fetch_user: 1]

  @behaviour Pleroma.Web.Auth.Authenticator
  @base Pleroma.Web.Auth.PleromaAuthenticator

  @connection_timeout 10_000
  @search_timeout 10_000

  defdelegate get_registration(conn), to: @base
  defdelegate create_from_registration(conn, registration), to: @base
  defdelegate handle_error(conn, error), to: @base
  defdelegate auth_template, to: @base
  defdelegate oauth_consumer_template, to: @base

  def get_user(%Plug.Conn{} = conn) do
    with {:ldap, true} <- {:ldap, Pleroma.Config.get([:ldap, :enabled])},
         {:ok, {name, password}} <- fetch_credentials(conn),
         %User{} = user <- ldap_user(name, password) do
      {:ok, user}
    else
      {:ldap, _} ->
        @base.get_user(conn)

      error ->
        error
    end
  end

  defp ldap_user(name, password) do
    ldap = Pleroma.Config.get(:ldap, [])
    host = Keyword.get(ldap, :host, "localhost")
    port = Keyword.get(ldap, :port, 389)
    ssl = Keyword.get(ldap, :ssl, false)
    sslopts = Keyword.get(ldap, :sslopts, [])

    options =
      [{:port, port}, {:ssl, ssl}, {:timeout, @connection_timeout}] ++
        if sslopts != [], do: [{:sslopts, sslopts}], else: []

    case :eldap.open([to_charlist(host)], options) do
      {:ok, connection} ->
        try do
          if Keyword.get(ldap, :tls, false) do
            :application.ensure_all_started(:ssl)

            case :eldap.start_tls(
                   connection,
                   Keyword.get(ldap, :tlsopts, []),
                   @connection_timeout
                 ) do
              :ok ->
                :ok

              error ->
                Logger.error("Could not start TLS: #{inspect(error)}")
            end
          end

          bind_user(connection, ldap, name, password)
        after
          :eldap.close(connection)
        end

      {:error, error} ->
        Logger.error("Could not open LDAP connection: #{inspect(error)}")
        {:error, {:ldap_connection_error, error}}
    end
  end

  defp bind_user(connection, ldap, name, password) do
    uid = Keyword.get(ldap, :uid, "cn")
    base = Keyword.get(ldap, :base)
    search = Keyword.get(ldap, :search, false)
    search_attr = Keyword.get(ldap, :search_attr)
    search_group = Keyword.get(ldap, :search_group)
    bind_dn = Keyword.get(ldap, :bind_dn)
    bind_pass = Keyword.get(ldap, :bind_pass)

    with {:ok, dn, attributes} <- fetch_dn(connection, base, uid, name, search, search_attr, search_group, bind_dn, bind_pass),
      :ok <- :eldap.simple_bind(connection, dn, password),
      {:ok, real_name} <- get_real_name(attributes, uid, name, search) do
        case fetch_user(real_name) do
          %User{} = user ->
            user

          _ ->
            register_user(connection, base, uid, real_name, bind_dn, bind_pass)
        end
    else
      error ->
        Logger.error("Could not bind user #{name} on LDAP: #{inspect(error)}")
        {:error, {:ldap_bind_error, error}}
    end
  end

  defp fetch_dn(connection, base, uid, name, search, search_attr, search_group, bind_dn, bind_pass) do
    if search do
      attr = if search_attr, do: search_attr, else: uid
      filter = if search_group do
        :eldap.and([
          :eldap.equalityMatch(~c"memberOf", to_charlist(search_group)),
          :eldap.equalityMatch(to_charlist(attr), to_charlist(name))
        ])
      else
        :eldap.equalityMatch(to_charlist(attr), to_charlist(name))
      end

      search_user(connection, base, filter, bind_dn, bind_pass)
    else
      {:ok, "#{uid}=#{name},#{base}", []}
    end
  end

  defp get_real_name(attributes, uid, name, search) do
    if search do
      case List.keyfind(attributes, to_charlist(uid), 0) do
        {_, [attr]} -> {:ok, :erlang.list_to_binary(attr)}
        _ -> {:error, {:missing_uid, uid}}
      end
    else
      {:ok, name}
    end
  end

  defp search_user(connection, base, filter, bind_dn, bind_pass) do
    if bind_dn && bind_pass do
      case :eldap.simple_bind(connection, bind_dn, bind_pass) do
        :ok -> :ok
        error -> Logger.warning("Could not bind to LDAP service account: #{inspect(error)}")
      end
    end

    case :eldap.search(connection, [
           {:base, to_charlist(base)},
           {:filter, filter},
           {:scope, :eldap.wholeSubtree()},
           {:timeout, @search_timeout}
         ]) do
      {:ok, {:eldap_search_result, [{:eldap_entry, dn, attributes}], _, _}} ->
        {:ok, dn, attributes}
      {:ok, {:eldap_search_result, [], _, _}} ->
        {:error, :user_not_found}
      error ->
        error
    end
  end

  defp register_user(connection, base, uid, name, bind_dn, bind_pass) do
    filter = :eldap.equalityMatch(to_charlist(uid), to_charlist(name))

    case search_user(connection, base, filter, bind_dn, bind_pass) do
      {:ok, _, attributes} ->
        params = %{
          name: name,
          nickname: name,
          password: nil
        }

        params =
          case List.keyfind(attributes, ~c"mail", 0) do
            {_, [mail]} -> Map.put_new(params, :email, :erlang.list_to_binary(mail))
            _ -> params
          end

        changeset = User.register_changeset_ldap(%User{}, params)

        case User.register(changeset) do
          {:ok, user} -> user
          error -> error
        end

      error ->
        Logger.error("Could not register user due to LDAP search: #{inspect(error)}")
        {:error, {:ldap_search_error, error}}
    end
  end
end

