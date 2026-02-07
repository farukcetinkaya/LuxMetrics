# Syntax Verification Script for AI Insights
# Run with: elixir verify_code.exs

files = Path.wildcard("lib/plausible/insights/**/*.ex") ++ ["lib/plausible/insights.ex"]

IO.puts "Verifying syntax for #{length(files)} files..."

Enum.each(files, fn file ->
  try do
    content = File.read!(file)
    Code.string_to_quoted!(content)
    IO.puts "✅ #{file} - OK"
  rescue
    e -> 
      IO.puts "❌ #{file} - SYNTAX ERROR"
      IO.inspect e
  end
end)

IO.puts "\nDone."
