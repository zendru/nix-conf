# WinBoat do nixpkgs com três ajustes locais no app:
# - usa um id válido para o QEMU no passthrough USB (o id "vid:pid" era
#   rejeitado pelo QEMU e o erro ficava só no console, sem chegar ao log);
# - lê o QMP em linhas JSON completas, sem quebrar quando uma resposta grande
#   chega dividida em vários chunks TCP;
# - passa a RX 5500 XT (vfio-pci) para a VM somente quando o boot atual é o
#   `windows-vfio`, removendo as entradas no boot normal do KDE/amdgpu e
#   recriando o container via `docker compose up` ao iniciar.
{ winboat }:
winboat.overrideAttrs (oldAttrs: {
  patches = (oldAttrs.patches or [ ]) ++ [
    ./winboat-usb-qmp.patch
    ./winboat-vfio-gpu.patch
  ];
})
