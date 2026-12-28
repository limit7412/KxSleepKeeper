require "ovr_overlaykit_cr"

# 画面の下の層は、共通のライブラリ ovr_overlaykit_cr が持つ。
#
# 描く先（Canvas）、SteamVR への接続（OverlayRepository）、レーザーの入力、押せる場所（Hit）、設定画面の行がそれにあたる。
# ここでは、ライブラリの型へ Dashboard の中の名前を付ける。
# どの OS でも使える型だけを並べ、Windows でしか使えない描画先は下で読み分ける。
module Dashboard
  alias Color = OvrOverlaykit::Color
  alias Align = OvrOverlaykit::Align
  alias Canvas = OvrOverlaykit::Canvas
  alias Hit = OvrOverlaykit::Hit
  alias Click = OvrOverlaykit::Click
  alias PointerKind = OvrOverlaykit::PointerKind
  alias PointerEvent = OvrOverlaykit::PointerEvent
  alias Input = OvrOverlaykit::Input
  alias OverlayRepository = OvrOverlaykit::OverlayRepository
  alias SharedOpenVROverlay = OvrOverlaykit::SharedOpenVROverlay
  # 設定画面の行、タブ、下の帯。設定のページ（SettingsPage）がこの形を受け取って並べる。
  alias SettingKind = OvrOverlaykit::SettingKind
  alias Setting = OvrOverlaykit::Setting
  alias SettingsBar = OvrOverlaykit::SettingsBar
  alias SettingsTab = OvrOverlaykit::SettingsTab

  {% if flag?(:windows) %}
    alias GdiplusCanvas = OvrOverlaykit::GdiplusCanvas
    alias D3D11Texture = OvrOverlaykit::D3D11Texture
  {% end %}
end
