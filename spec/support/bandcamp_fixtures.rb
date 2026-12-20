# frozen_string_literal: true

module BandcampFixtures
  FAN_ID = 123
  REDOWNLOAD_URL = 'https://bandcamp.com/redownload/%s'
  DOWNLOAD_URL = 'https://bandcamp.com/download/album?id=%d'

  module_function

  def pagedata_page(blob)
    %(<div id="pagedata" data-blob="#{CGI.escapeHTML(JSON.generate(blob))}"></div>)
  end

  def tralbum_page(artist:, title:, id:, item_type: 'album')
    %(<div data-tralbum='#{CGI.escapeHTML(JSON.generate(tralbum_blob(artist, title, id, item_type)))}'></div>)
  end

  def tralbum_blob(artist, title, id, item_type)
    { 'artist' => artist, 'current' => { 'title' => title }, 'id' => id, 'item_type' => item_type }
  end

  # The sale item type doubles as the tralbum type.
  def sale_item(id:, artist:, title:, type: 'a', **extra)
    {
      'sale_item_type' => type,
      'sale_item_id' => id,
      'band_name' => artist,
      'item_title' => title,
      'tralbum_type' => type
    }.merge(extra)
  end

  def item_key(item)
    "#{item['sale_item_type']}#{item['sale_item_id']}"
  end

  def redownload_url(key)
    format(REDOWNLOAD_URL, key)
  end

  # Hidden items take their download URL from collection_data, as live pagedata does.
  def collection_blob(items, hidden: [], downloadable: true, last_token: nil, visible_count: nil)
    everyone = items + hidden
    blob = {
      'collection_count' => items.length,
      'fan_data' => { 'fan_id' => FAN_ID },
      'item_cache' => { 'collection' => by_key(items), 'hidden' => by_key(hidden) },
      'collection_data' => {
        'item_count' => items.length,
        'last_token' => last_token,
        'redownload_urls' => downloadable ? urls_by_key(everyone) : {}
      },
      'hidden_data' => { 'item_count' => hidden.length, 'last_token' => nil }
    }
    blob['visible_item_count'] = visible_count unless visible_count.nil?
    blob
  end

  def page_response(items, more_available: false, last_token: nil)
    {
      'items' => items,
      'redownload_urls' => urls_by_key(items),
      'more_available' => more_available,
      'last_token' => last_token
    }
  end

  def cookie_line(name, value, host: '.bandcamp.com', secure: true)
    [host, 'TRUE', '/', secure ? 'TRUE' : 'FALSE', '2000000000', name, value].join("\t")
  end

  def by_key(items)
    items.to_h { |item| [item_key(item), item] }
  end

  def urls_by_key(items)
    items.to_h { |item| [key = item_key(item), redownload_url(key)] }
  end
end
