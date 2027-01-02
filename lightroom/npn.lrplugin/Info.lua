return {
  LrSdkVersion = 10.0,
  LrSdkMinimumVersion = 6.0,
  LrToolkitIdentifier = "network.naturephotographers.lightroom",
  LrPluginName = "NPN",
  LrPluginInfoUrl = "https://www.naturephotographers.network/",
  VERSION = { major = 0, minor = 1, revision = 0 },

  -- File > Plug-in Extras, in every module.
  LrExportMenuItems = {
    {
      title = "Send to NPN…",
      file = "SendToNpn.lua",
      enabledWhen = "photosSelected",
    },
    {
      title = "Save the camera's own version (test)…",
      file = "SaveCameraVersion.lua",
      enabledWhen = "photosSelected",
    },
  },
}
