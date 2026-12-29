exec swayidle -w \
  timeout 900 'wildos-detach lock wildos-lock' \
  timeout 960 'umbriel msg dpms-off' \
  resume 'umbriel msg dpms-on' \
  before-sleep 'wildos-detach lock wildos-lock'
