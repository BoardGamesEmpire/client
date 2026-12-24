## 0.0.1

* Initial release (#238): the list of a server's plugins, gated on the
  session's access to the `Plugin` resource type. Server-only: nothing is
  cached.
* A plugin's page, with its Server switch (#238). Switching off asks first,
  and the page reads the plugin again after every answer.
* `readPluginNames`, which the DataGateway screens use to name the plugin a
  DataGateway comes from (#962).
