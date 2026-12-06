require "rails_helper"

RSpec.describe VoyageQuota do
  before { described_class.reset! }

  def use(times, visitor)
    times.times { described_class.consume!(visitor) }
  end

  it "allows PER_MINUTE calls per visitor and refuses the next one" do
    expect { use(VoyageQuota::PER_MINUTE, "1.2.3.4") }.not_to raise_error
    expect { described_class.consume!("1.2.3.4") }.to raise_error(VoyageQuota::Exceeded)
  end

  it "counts each visitor separately" do
    use(VoyageQuota::PER_MINUTE, "1.2.3.4")

    expect { described_class.consume!("5.6.7.8") }.not_to raise_error
  end

  it "starts a fresh count in the next minute" do
    now = Time.at(1_800_000_000) # start of a minute
    allow(Time).to receive(:now).and_return(now)
    use(VoyageQuota::PER_MINUTE, "1.2.3.4")

    allow(Time).to receive(:now).and_return(now + 60)
    expect { described_class.consume!("1.2.3.4") }.not_to raise_error
  end

  it "does not limit calls made outside a web request" do
    expect { use(VoyageQuota::PER_MINUTE + 1, nil) }.not_to raise_error
  end

  it "is a VoyageClient::Error, so callers fall back the same way as when Voyage is down" do
    expect(VoyageQuota::Exceeded.ancestors).to include(VoyageClient::Error)
  end
end
