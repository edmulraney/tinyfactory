# Test case: continued session
test_continued_session() {
  local first_transcript=$(mktemp)
  local second_transcript=$(mktemp)
  
  cat > "$first_transcript" <<EOF
{"init": {"message": {"session_id": "test123"}}, "total_cost_usd": "2.32"}
EOF
  
  cat > "$second_transcript" <<EOF
{"init": {"message": {"session_id": "test123"}}, "total_cost_usd": "2.42"}
EOF
  
  run sessions_of "$first_transcript" "$second_transcript"
  assert_equal "$output" "test123
0.10"
  
  rm "$first_transcript" "$second_transcript"
}