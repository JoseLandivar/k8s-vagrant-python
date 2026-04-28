# Cluster Kubernetes con Vagrant + Backend Python

Proyecto de aprendizaje que monta un cluster Kubernetes real (1 master + 2 workers)
sobre VirtualBox usando Vagrant, y despliega una API REST hecha en Python (FastAPI)
containerizada con Docker.

El objetivo no es solo "que funcione", sino entender **cada pieza** que interviene:
desde los módulos del kernel que k8s exige, hasta cómo un Service balancea tráfico
entre réplicas.

---

## Arquitectura

```
HOST (Debian 12)
│
├── kubectl ──────────────────► API Server (192.168.56.10:6443)
│
├── VirtualBox + Vagrant
│
└── Red privada host-only 192.168.56.0/24
    │
    ├── k8s-master   192.168.56.10   (control-plane)
    │   ├── etcd
    │   ├── kube-apiserver
    │   ├── kube-scheduler
    │   ├── kube-controller-manager
    │   ├── coredns x2
    │   ├── kube-proxy
    │   └── kube-flannel
    │
    ├── k8s-worker1  192.168.56.11   (worker)
    │   ├── kubelet + containerd
    │   ├── kube-proxy
    │   ├── kube-flannel
    │   └── pods de la app (tasks-api)
    │
    └── k8s-worker2  192.168.56.12   (worker)
        └── (igual que worker1)
```

**Stack:**

| Capa | Herramienta | Versión |
|---|---|---|
| Aplicación | FastAPI + Pydantic | 0.115 / 2.10 |
| Servidor ASGI | uvicorn | 0.34 |
| Imagen base | python:3.11-slim | - |
| Runtime | containerd | 1.6 |
| CNI (red de pods) | Flannel | latest |
| Orquestación | Kubernetes | 1.32 |
| VMs | Vagrant + VirtualBox | 2.4 / 7.x |
| OS de las VMs | Debian 12 (bento/debian-12) | - |

---

## Prerrequisitos

En tu máquina host necesitas:

| Herramienta | Para qué |
|---|---|
| VirtualBox | Hipervisor para correr las VMs |
| Vagrant | Provisionar las VMs de forma reproducible |
| Docker | Construir la imagen del backend |
| kubectl | CLI para hablar con el cluster |
| 6 GB de RAM libre | 2 GB por cada una de las 3 VMs |
| ~10 GB de disco libre | Boxes + imágenes + VMs |
| Virtualización VT-x / AMD-V | Habilitada en BIOS |

### Instalación rápida (Debian 12)

```bash
# VirtualBox + Vagrant
sudo apt update && sudo apt install -y virtualbox
wget -O- https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com bookworm main" | sudo tee /etc/apt/sources.list.d/hashicorp.list
sudo apt update && sudo apt install -y vagrant

# Docker
sudo apt install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian bookworm stable" | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt update && sudo apt install -y docker-ce docker-ce-cli containerd.io
sudo usermod -aG docker $USER     # cerrar sesion despues

# kubectl
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
rm kubectl
```

---

## Estructura del proyecto

```
k8s-vagrant-python/
├── Vagrantfile              # Definicion de las 3 VMs
├── scripts/
│   ├── common.sh            # Bootstrap comun (kernel, containerd, kubelet)
│   ├── master.sh            # kubeadm init + Flannel + join script
│   └── worker.sh            # kubeadm join al cluster
├── backend/
│   ├── app.py               # API REST (FastAPI)
│   ├── requirements.txt     # Dependencias Python
│   ├── Dockerfile           # Imagen tasks-api:1.0
│   └── .dockerignore
├── k8s/
│   ├── 00-namespace.yaml    # Namespace "tasks"
│   ├── 01-deployment.yaml   # Deployment con 3 replicas
│   └── 02-service.yaml      # Service NodePort en :30080
└── README.md
```

---

## Despliegue paso a paso

### 1. Construir la imagen Docker en el host

```bash
cd backend
docker build -t tasks-api:1.0 .
docker images tasks-api          # confirma que existe
cd ..
```

La imagen queda en el daemon Docker del host, **no** en las VMs todavia.

### 2. Levantar el cluster

```bash
vagrant up
```

Tarda 20-30 minutos la primera vez (descarga el box ~500 MB y aprovisiona los 3 nodos).
Cuando termina, las VMs estan corriendo y el master ya genero el archivo `admin.conf`
(kubeconfig) en la raiz del proyecto.

### 3. Configurar kubectl en el host

```bash
mkdir -p ~/.kube
cp admin.conf ~/.kube/config
chmod 600 ~/.kube/config
kubectl get nodes        # los 3 deben aparecer Ready
```

Salida esperada:

```
NAME          STATUS   ROLES           AGE   VERSION
k8s-master    Ready    control-plane   5m    v1.32.x
k8s-worker1   Ready    <none>          3m    v1.32.x
k8s-worker2   Ready    <none>          1m    v1.32.x
```

### 4. Cargar la imagen en cada nodo

Como Kubernetes corre en las VMs (no en tu host), la imagen `tasks-api:1.0`
necesita estar disponible **en el containerd de cada nodo**. La opcion mas
directa para un cluster local: exportar la imagen a un tar y cargarla via `ctr`.

```bash
# Exportar imagen del host
docker save tasks-api:1.0 -o tasks-api.tar

# Cargar en los 3 nodos (la carpeta del proyecto se monta en /vagrant dentro de cada VM)
for vm in k8s-master k8s-worker1 k8s-worker2; do
  vagrant ssh $vm -c "sudo ctr -n k8s.io images import /vagrant/tasks-api.tar"
done
```

El namespace `k8s.io` de containerd es donde Kubernetes busca imagenes. Si la cargas
en otro namespace (ej. `default`), kubelet no la encuentra.

### 5. Aplicar los manifiestos

```bash
kubectl apply -f k8s/
```

Verificar:

```bash
kubectl get all -n tasks
```

Deberias ver:

```
NAME                            READY   STATUS    RESTARTS   AGE
pod/tasks-api-xxx-yyy           1/1     Running   0          30s
pod/tasks-api-xxx-zzz           1/1     Running   0          30s
pod/tasks-api-xxx-www           1/1     Running   0          30s

NAME                TYPE       CLUSTER-IP    PORT(S)          AGE
service/tasks-api   NodePort   10.x.x.x      8000:30080/TCP   30s

NAME                        READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/tasks-api   3/3     3            3           30s
```

### 6. Probar la API

```bash
# Endpoint raiz (incluye el hostname del pod -> util para ver el balanceo)
curl http://192.168.56.10:30080/

# Crear una tarea
curl -X POST http://192.168.56.10:30080/tasks \
  -H "Content-Type: application/json" \
  -d '{"title": "Primera tarea"}'

# Listar tareas
curl http://192.168.56.10:30080/tasks

# Ver el balanceo entre los 3 pods
for i in $(seq 1 6); do
  curl -s http://192.168.56.10:30080/ | python3 -c "import sys, json; print(json.load(sys.stdin)['pod'])"
done
```

La doc Swagger autogenerada esta en `http://192.168.56.10:30080/docs`.

---

## Conceptos clave aprendidos

### Por que swap se desactiva

Kubernetes calcula la memoria disponible para programar pods. Si el SO usa swap,
los calculos se vuelven impredecibles (un pod podria estar "swappeando" sin que
k8s lo sepa). Por eso **kubelet falla al arrancar si detecta swap activo**.

### Por que kubelet necesita `--node-ip`

Las VMs de Vagrant tienen dos interfaces:
- `eth0`: NAT para tener internet
- `eth1`: red privada host-only (192.168.56.x)

Sin `--node-ip`, kubelet anuncia su IP de NAT (que es la misma en todas las VMs y no
es accesible entre ellas). Hay que forzarlo a usar la IP de eth1.

### Por que Flannel necesita `--iface=eth1`

Mismo problema: por defecto Flannel detecta la "interfaz por defecto" que es eth0,
y los pods en distintos nodos no pueden hablarse entre si. El patch al manifiesto
de Flannel le dice "usa eth1 para el tunel entre nodos".

### Pods son efimeros y stateless

Cada pod tiene su propia memoria. Si la app guarda estado en RAM (como esta API
de demostracion), las 3 replicas tendran "vistas" diferentes de los datos. Esto
NO es un bug: es por diseno. En aplicaciones reales se usa una base de datos
externa o `PersistentVolume` para persistencia compartida.

### Probes: liveness vs readiness

| Probe | Si falla | Para que sirve |
|---|---|---|
| **liveness** | k8s reinicia el pod | Recuperarse de cuelgues |
| **readiness** | k8s deja de mandar trafico al pod (sin matarlo) | Evitar trafico durante arranque |

### NodePort vs ClusterIP vs LoadBalancer

| Tipo | Donde es accesible |
|---|---|
| **ClusterIP** (default) | Solo dentro del cluster |
| **NodePort** | Desde fuera, abriendo un puerto en cada nodo |
| **LoadBalancer** | Desde fuera, pidiendo un LB a la nube (AWS/GCP/Azure) |

---

## Comandos kubectl utiles

```bash
# Ver todo en un namespace
kubectl get all -n tasks

# Detalle de un pod (eventos, probes, container status)
kubectl describe pod <nombre> -n tasks

# Logs
kubectl logs <pod> -n tasks
kubectl logs -l app=tasks-api -n tasks --tail=50 -f      # logs de todos los pods

# Shell dentro de un pod
kubectl exec -it <pod> -n tasks -- /bin/bash

# Escalar replicas en caliente
kubectl scale deployment tasks-api -n tasks --replicas=5

# Reiniciar todos los pods (rolling)
kubectl rollout restart deployment tasks-api -n tasks
kubectl rollout status deployment tasks-api -n tasks

# Eventos del cluster (clave para debugging)
kubectl get events -n tasks --sort-by='.lastTimestamp'

# Recursos consumidos (requiere metrics-server)
kubectl top pods -n tasks
kubectl top nodes
```

---

## Experimentos sugeridos

### Auto-healing: matar un pod

```bash
kubectl delete pod -n tasks $(kubectl get pods -n tasks -l app=tasks-api -o jsonpath='{.items[0].metadata.name}')
kubectl get pods -n tasks -w        # Ctrl+C para salir
```

Veras un pod "Terminating" y casi al instante uno nuevo "ContainerCreating". Siempre 3.

### Escalar bajo demanda

```bash
kubectl scale deployment tasks-api -n tasks --replicas=10
kubectl get pods -n tasks -o wide       # 10 pods distribuidos en los 2 workers
kubectl scale deployment tasks-api -n tasks --replicas=2
```

### Apagar un nodo y ver la reaccion

```bash
vagrant halt k8s-worker2

# Esperar ~5 minutos
kubectl get nodes               # worker2 NotReady
kubectl get pods -n tasks -o wide   # k8s recrea los pods en worker1

vagrant up k8s-worker2          # vuelve a unirse, los pods quedan donde estan
```

---

## Troubleshooting

### `vagrant up` falla en la mitad

```bash
vagrant destroy -f
vagrant up
```

Es mas rapido recrear que hacer surgery. Las VMs se crean desde cero en ~10 min.

### Pods en `ImagePullBackOff`

La imagen no existe en containerd del nodo donde se programo el pod. Verifica:

```bash
vagrant ssh k8s-worker1 -c "sudo ctr -n k8s.io images ls -q | grep tasks-api"
```

Si no esta, vuelve a correr el paso 4 (carga de imagen).

### `kubectl get nodes` muestra los nodos NotReady

Probablemente Flannel no termino de instalarse. Espera 1-2 minutos. Si sigue:

```bash
kubectl get pods -n kube-flannel
kubectl logs -n kube-flannel <pod-flannel>
```

### `kubectl` no conecta desde el host

```bash
ls -la ~/.kube/config            # debe existir
cat ~/.kube/config | grep server # debe apuntar a https://192.168.56.10:6443
ping 192.168.56.10               # la VM master debe responder
```

### Olvide los IDs/nombres de los pods

Todo se descubre con `kubectl get`. Si no aparece nada:

```bash
kubectl get pods -A             # -A = todos los namespaces
```

---

## Limpieza

Para borrar solo los recursos de la app (las VMs siguen):

```bash
kubectl delete -f k8s/
```

Para apagar las VMs sin borrarlas:

```bash
vagrant halt
```

Para destruir todo (recupera ~10 GB de disco):

```bash
vagrant destroy -f
rm -f admin.conf join.sh tasks-api.tar
```

---

## Que sigue (proximos pasos sugeridos)

1. **ConfigMap y Secret**: pasar configuracion (URL de DB, API keys) sin tocar la imagen.
2. **Ingress**: reemplazar el NodePort por un dominio + reverse proxy (nginx-ingress + dnsmasq).
3. **HorizontalPodAutoscaler**: escalar replicas automaticamente segun CPU/memoria.
4. **Persistencia**: agregar PostgreSQL como Deployment + PersistentVolume, y conectar la API.
5. **Rolling update**: subir version `tasks-api:2.0` y ver el despliegue sin downtime.
6. **Helm**: empaquetar todos los manifiestos en un chart reutilizable.
7. **Observability**: instalar Prometheus + Grafana en el cluster para metricas.


------------------------------------------------------------------------------------------------------------------------------

● Te muestro todas las formas de conectarte a lo que armamos. Primero verifico que sigue todo en pie.                                                                                         
                                                                                           
● Bash(cd /home/joselandivar/Documents/k8s-vagrant-python
      echo "=== VMs ==="…)                                                                                                                                                                    
  ⎿  === VMs ===
     k8s-master                running (virtualbox)                                                                                                                                           
     k8s-worker1               running (virtualbox)                                                                                                                                           
     … +13 lines (ctrl+o to expand)                                                                                                                                                           
                                                            
● Todo sigue corriendo. Aquí van todas las formas de conectarte, ordenadas de la más útil a la más interna.                                                                                   
                                                                                           
  ---                                                                                                                                                                                         
  1. 🌐 Desde el navegador (la más cómoda)                                                                                                                                                    
                                                                                                                                                                                              
  Abre en tu navegador cualquiera de estas URLs — funcionan las 3, da igual cuál uses:                                                                                                        
                                                                                                                                                                                              
  http://192.168.56.10:30080/docs       ← master                                                                                                                                              
  http://192.168.56.11:30080/docs       ← worker1                                                                                                                                             
  http://192.168.56.12:30080/docs       ← worker2                                                                                                                                             
                                                                                                                                                                                              
  Te aparece Swagger UI (auto-generado por FastAPI). Desde ahí puedes:                                                                                                                        
                                                                                                                                                                                              
  - Ver los 5 endpoints                                                                                                                                                                       
  - Click en uno → "Try it out" → llenas el JSON → "Execute"                                                                                                                                  
  - Te muestra la respuesta, el código de status, y hasta el comando curl equivalente                                                                                                         
                                                                                                                                                                                              
  URLs adicionales útiles:                                                                                                                                                                    
                                                                                                                                                                                              
  http://192.168.56.10:30080/           ← endpoint raíz (verás el hostname del pod)                                                                                                         
  http://192.168.56.10:30080/health     ← health check                                                                                                                                        
  http://192.168.56.10:30080/tasks      ← lista de tareas                                                                                                                                     
  http://192.168.56.10:30080/redoc      ← otra versión de la doc (más bonita para leer)                                                                                                       
                                                                                                                                                                                              
  ---                                                                                                                                                                                       
  2. 💻 Desde la terminal con curl                                                                                                                                                            
                                                                                                                                                                                            
  # Endpoint raíz
  curl http://192.168.56.10:30080/                                                                                                                                                            
   
  # Crear una tarea                                                                                                                                                                           
  curl -X POST http://192.168.56.10:30080/tasks \           
    -H "Content-Type: application/json" \                                                                                                                                                     
    -d '{"title": "Hola desde curl"}'
                                                                                                                                                                                              
  # Listar tareas                                                                                                                                                                             
  curl http://192.168.56.10:30080/tasks
                                                                                                                                                                                              
  # Borrar una tarea                                        
  curl -X DELETE http://192.168.56.10:30080/tasks/<id-de-la-tarea>
                                                                                                                                                                                              
  ---
  3. 🎛️  Hablar con el cluster con kubectl (administración)                                                                                                                                    
                                                                                                                                                                                              
  # Ver todo lo de la API
  kubectl get all -n tasks                                                                                                                                                                    
                                                            
  # Ver los pods con detalle (qué nodo, qué IP)                                                                                                                                               
  kubectl get pods -n tasks -o wide                         
                                                                                                                                                                                              
  # Ver logs de la API en tiempo real                                                                                                                                                         
  kubectl logs -n tasks -l app=tasks-api -f
                                                                                                                                                                                              
  # Escalar a más réplicas                                                                                                                                                                    
  kubectl scale deployment tasks-api -n tasks --replicas=5
                                                                                                                                                                                              
  # Reiniciar todos los pods (rolling restart)                                                                                                                                                
  kubectl rollout restart deployment tasks-api -n tasks
                                                                                                                                                                                              
  ---                                                       
  4. 🔐 Entrar a una VM por SSH (para ver entrañas)                                                                                                                                           
                                                                                                                                                                                              
  cd ~/Documents/k8s-vagrant-python
  vagrant ssh k8s-master      # o k8s-worker1, k8s-worker2                                                                                                                                    
                                                                                                                                                                                              
  Una vez adentro, eres el usuario vagrant. Puedes:                                                                                                                                           
                                                                                                                                                                                              
  sudo -i                                        # convertirte en root                                                                                                                        
  kubectl get nodes                              # kubectl también funciona desde aquí                                                                                                        
  sudo ctr -n k8s.io images ls | grep tasks-api  # ver imágenes en containerd                                                                                                                 
  sudo crictl ps                                 # ver contenedores corriendo en este nodo                                                                                                    
  exit                                                                                                                                                                                        
                                                                                                                                                                                              
  ---                                                                                                                                                                                         
  5. 🐚 Meterte DENTRO de un pod (dentro del contenedor Python)
                                                                                                                                                                                              
  # Lista los pods y mete shell en el primero
  POD=$(kubectl get pods -n tasks -l app=tasks-api -o jsonpath='{.items[0].metadata.name}')                                                                                                   
  kubectl exec -it -n tasks $POD -- /bin/bash                                                                                                                                                 
                                                                                                                                                                                              
  Estás dentro del contenedor. Prueba:                                                                                                                                                        
  ls                  # verás app.py                        
  ps aux              # verás uvicorn corriendo                                                                                                                                               
  env | grep KUB      # variables de entorno que k8s inyecta                                                                                                                                  
  exit                                                                                                                                                                                        
                                                                                                                                                                                              
  ---                                                                                                                                                                                         
  📌 Resumen rápido de URLs y comandos                                                                                                                                                        
                                                                                                                                                                                              
  ┌────────────────────────────┬────────────────────────────────────────────────────────┐
  │         Quiero...          │                          Cómo                          │                           
  ├────────────────────────────┼────────────────────────────────────────────────────────┤
  │ Probar la API en navegador │ http://192.168.56.10:30080/docs                        │
  ├────────────────────────────┼────────────────────────────────────────────────────────┤
  │ Hacer requests HTTP        │ curl http://192.168.56.10:30080/...                    │                                                                                                    ├────────────────────────────┼────────────────────────────────────────────────────────┤                                                               
  │ Administrar el cluster     │ kubectl ...                                            │                                                                                                     
  ├────────────────────────────┼────────────────────────────────────────────────────────┤                                                                                                     
  │ Entrar a una VM            │ vagrant ssh k8s-master (desde la carpeta del proyecto) │
  ├────────────────────────────┼────────────────────────────────────────────────────────┤                                                                                                     
  │ Entrar a un pod            │ kubectl exec -it -n tasks <pod> -- /bin/bash           │
  ├────────────────────────────┼────────────────────────────────────────────────────────┤                                                                                                     
  │ Ver logs de la API         │ kubectl logs -n tasks -l app=tasks-api -f              │
  ├────────────────────────────┼────────────────────────────────────────────────────────┤                                                                                                     
  │ Apagar VMs sin borrarlas   │ vagrant halt                                           │
  ├────────────────────────────┼────────────────────────────────────────────────────────┤                                                                                                     
  │ Volver a encenderlas       │ vagrant up                                             │
  └────────────────────────────┴────────────────────────────────────────────────────────┘                                                                                                     
   
  ---                                                                                                                                                                                         
  ⚠️  Si después de apagar tu PC vuelves a entrar y no funciona
                                                                                                                                                                                              
  cd ~/Documents/k8s-vagrant-python
  vagrant up                # reinicia las VMs (no las recrea)                                                                                                                                
  kubectl get nodes         # debería mostrar los 3 Ready en ~30 segundos                                                                                                                     
                                                                                                                                                                                              
  Si quieres, te abro http://192.168.56.10:30080/docs ahora mismo en una pestaña? Solo abre tu navegador y pega esa URL — verás la API en vivo.                                               
                                 