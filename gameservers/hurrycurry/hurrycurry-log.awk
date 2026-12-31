# Log filter for the Hurry Curry! server's output (start.sh, mawk -W interactive).
#
# - A line starting with "[bipops" is indented by one space, so server output (player text
#   in an error message, for example) cannot fake the ready or player count lines.
# - The lines of the manager's own probe connection (hurrycurry-info.py from 127.0.0.1 every
#   30 s) are dropped: its connect and close lines, and the "Game unpaused" / "Game paused:
#   Server empty" line the server prints right after each one on an empty server. Players
#   never connect from 127.0.0.1 (the platform maps the port from outside the container).
{
  if ($0 ~ /^\[bipops/) { print " " $0; skip = 0; next }
  if (match($0, /\] conn#[0-9]+ Client connected \(127\.0\.0\.1:[0-9]+\)$/)) {
    id = $0; sub(/^.*\] conn#/, "", id); sub(/ .*$/, "", id)
    probe[id] = 1; skip = 1; next
  }
  if (match($0, /\] conn#[0-9]+ /)) {
    id = $0; sub(/^.*\] conn#/, "", id); sub(/ .*$/, "", id)
    if (id in probe) {
      if ($0 ~ /closed the connection$/) delete probe[id]
      skip = 1; next
    }
  }
  if (skip && ($0 ~ /\] Game unpaused$/ || $0 ~ /\] Game paused: Server empty$/)) { skip = 0; next }
  skip = 0
  print
}
