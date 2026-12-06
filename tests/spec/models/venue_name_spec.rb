require "rails_helper"

RSpec.describe VenueName do
  it "uses reviewed names for lowercase and duplicated imported labels" do
    expect(described_class.display("neural information processing systems")).to eq("Neural Information Processing Systems (NeurIPS)")
    expect(described_class.display("Proceedings - IEEE International Conference on Robotics and Automation/Proceedings"))
      .to eq("IEEE International Conference on Robotics and Automation (ICRA)")
    expect(described_class.display("Lecture notes in computer science")).to eq("Lecture Notes in Computer Science")
  end

  it "cleans import formatting and keeps meaningful case and distinct venue names" do
    expect(described_class.display("  ScholarsArchive  (Brigham Young University) ")).to eq("ScholarsArchive (Brigham Young University)")
    expect(described_class.display("Applied Geoscience &amp; Energy")).to eq("Applied Geoscience & Energy")
    expect(described_class.display("&#35745;&#31639;&#26426;&#31185;&#23398;")).to eq("计算机科学")
    expect(described_class.display("arXiv (Cornell University)")).to eq("arXiv (Cornell University)")
    expect(described_class.display("NeurIPS Workshop on Learning")).to eq("NeurIPS Workshop on Learning")
    expect(described_class.display("13")).to eq("Unknown venue")
    expect(described_class.display(nil)).to eq("Unknown venue")
  end
end
