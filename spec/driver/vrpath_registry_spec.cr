require "../spec_helper"
require "file_utils"
require "../../src/driver/vrpath_registry"

private def with_steamvr(external : String, &)
  root = File.join(Dir.tempdir, "kxsk-vrpath-#{Random::Secure.hex(6)}")
  runtime = File.join(root, "SteamVR")
  Dir.mkdir_p(File.join(runtime, "bin", "win64"))
  File.write(File.join(runtime, "bin", "win64", "vrpathreg.exe"), "")
  config = File.join(root, "openvrpaths.vrpath")
  File.write(config, %({"runtime": [#{runtime.to_json}], "external_drivers": #{external}, "version": 1}))
  begin
    yield config, runtime
  ensure
    FileUtils.rm_rf(root)
  end
end

describe Driver::VrpathRegistry do
  it "登録してあるドライバのフォルダを読む" do
    with_steamvr(%(["C:\\\\Tools\\\\a", "C:\\\\Tools\\\\b"])) do |config, _runtime|
      Driver::VrpathRegistry.new(config).drivers.should eq ["C:\\Tools\\a", "C:\\Tools\\b"]
    end
  end

  it "external_drivers が null でも、空として読む" do
    with_steamvr("null") do |config, _runtime|
      registry = Driver::VrpathRegistry.new(config)
      registry.drivers.should be_empty
      registry.available?.should be_true
    end
  end

  it "設定ファイルが無ければ、使えないものとして扱う" do
    registry = Driver::VrpathRegistry.new(File.join(Dir.tempdir, "kxsk-no-such-#{Random::Secure.hex(6)}.vrpath"))
    registry.available?.should be_false
    registry.drivers.should be_empty
    registry.add("C:\\Tools\\a").should be_false
  end

  it "設定ファイルが壊れていれば、使えないものとして扱う" do
    with_steamvr("[]") do |config, _runtime|
      File.write(config, "{ 壊れている")
      Driver::VrpathRegistry.new(config).available?.should be_false
    end
  end

  it "登録と解除は、SteamVR に付属する vrpathreg へ頼む" do
    with_steamvr("[]") do |config, runtime|
      calls = [] of {String, Array(String)}
      runner = ->(executable : String, arguments : Array(String)) do
        calls << {executable, arguments}
        0.as(Int32?)
      end
      registry = Driver::VrpathRegistry.new(config, runner)

      registry.add("C:\\Tools\\a").should be_true
      registry.remove("C:\\Tools\\a").should be_true

      tool = File.join(runtime, "bin", "win64", "vrpathreg.exe")
      calls.should eq [{tool, ["adddriver", "C:\\Tools\\a"]}, {tool, ["removedriver", "C:\\Tools\\a"]}]
    end
  end

  it "vrpathreg が失敗したら、偽を返す" do
    with_steamvr("[]") do |config, _runtime|
      failing = ->(_executable : String, _arguments : Array(String)) { 1.as(Int32?) }
      Driver::VrpathRegistry.new(config, failing).add("C:\\Tools\\a").should be_false

      unstartable = ->(_executable : String, _arguments : Array(String)) { nil.as(Int32?) }
      Driver::VrpathRegistry.new(config, unstartable).add("C:\\Tools\\a").should be_false
    end
  end

  it "引数は括り、末尾の区切りを落とす" do
    Driver::VrpathRegistry.quote("C:\\Program Files\\a\\").should eq %("C:\\Program Files\\a")
  end
end
