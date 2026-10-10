# Pleroma: A lightweight social networking server
# Copyright © 2017-2022 Pleroma Authors <https://pleroma.social/>
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Pleroma.Web.RichMedia.Parsers.OEmbed do
  @youtube_hosts [
    "m.youtube.com",
    "music.youtube.com",
    "www.youtube.com",
    "youtu.be",
    "youtube-nocookie.com",
    "youtube.com"
  ]

  @youtube_oembed_endpoint "https://www.youtube.com/oembed"

  def parse(html, _data) do
    with elements = [_ | _] <- get_discovery_data(html),
         oembed_url when is_binary(oembed_url) <- get_oembed_url(elements),
         {:ok, oembed_data = %{"html" => html}} <- get_oembed_data(oembed_url) do
      %{oembed_data | "html" => Pleroma.HTML.filter_tags(html)}
    else
      _e -> %{}
    end
  end

  def direct_lookup(url) when is_binary(url) do
    with %URI{host: host} when is_binary(host) <- URI.parse(url),
         true <- String.downcase(host) in @youtube_hosts,
         canonical <- normalize_youtube_url(url),
         endpoint <-
           @youtube_oembed_endpoint <>
             "?url=" <> URI.encode_www_form(canonical) <> "&format=json",
         headers <- [{"user-agent", Pleroma.Application.user_agent() <> "; Bot"}],
         {:ok, %Tesla.Env{status: 200, body: body}} <- Pleroma.HTTP.get(endpoint, headers),
         {:ok, data} when is_map(data) <- Jason.decode(body) do
      data
      |> put_image_alias()
      |> filter_oembed_html()
    else
      _ -> %{}
    end
  end

  def direct_lookup(_), do: %{}

  defp get_discovery_data(html) do
    html |> Floki.find("link[type='application/json+oembed']")
  end

  defp get_oembed_url([{"link", attributes, _children} | _]) do
    Enum.find_value(attributes, fn {k, v} -> if k == "href", do: v end)
  end

  defp get_oembed_data(url) do
    with {:ok, %Tesla.Env{body: json}} <- Pleroma.Web.RichMedia.Helpers.rich_media_get(url) do
      Jason.decode(json)
    end
  end

  defp put_image_alias(%{"thumbnail_url" => thumbnail} = data) when is_binary(thumbnail) do
    Map.put_new(data, "image", thumbnail)
  end

  defp put_image_alias(data), do: data

  defp normalize_youtube_url(url) do
    case URI.parse(url) do
      %URI{scheme: "http", host: host} = uri when is_binary(host) ->
        %{uri | scheme: "https"} |> URI.to_string()

      _ ->
        url
    end
  end

  defp filter_oembed_html(%{"html" => html} = data) when is_binary(html) do
    %{data | "html" => Pleroma.HTML.filter_tags(html)}
  end

  defp filter_oembed_html(data), do: data
end
