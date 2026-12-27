require "ovr_overlaykit_cr"

# 画面の下の層は、共通のライブラリ ovr_overlaykit_cr が持つ。
#
# 描く先（Canvas）、SteamVR への接続（OverlayRepository）、レーザーの入力、押せる場所（Hit）がそれにあたる。
# ここでは、ライブラリの型へ Dashboard の中の名前を付ける。
# どの OS でも使える型だけを並べ、Windows でしか使えない描画先は下で読み分ける。
module Dashboard
  alias Color = OvrOverlaykit::Color
  alias Align = OvrOverlaykit::Align
  alias Canvas = OvrOverlaykit::Canvas
  alias Hit = OvrOverlaykit::Hit
  alias Click = OvrOverlaykit::Click
  alias PointerEvent = OvrOverlaykit::PointerEvent
  alias Input = OvrOverlaykit::Input
  alias OverlayRepository = OvrOverlaykit::OverlayRepository
  alias SharedOpenVROverlay = OvrOverlaykit::SharedOpenVROverlay

  {% if flag?(:windows) %}
    alias GdiplusCanvas = OvrOverlaykit::GdiplusCanvas
    alias D3D11Texture = OvrOverlaykit::D3D11Texture
  {% end %}
end
