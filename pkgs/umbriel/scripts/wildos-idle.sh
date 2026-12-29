exec swayidle -w \
  timeout 900 'swaylock -f -c 0b0e14' \
  timeout 960 'umbriel msg dpms-off' \
  resume 'umbriel msg dpms-on' \
  before-sleep 'swaylock -f -c 0b0e14'
