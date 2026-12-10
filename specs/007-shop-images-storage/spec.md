# Spec 007 — Bucket y credenciales de imágenes de tienda

## Contexto y objetivo

El vendedor podrá personalizar su tienda con un logo propio. account-api guardará ese logo en un almacenamiento compatible con S3 y lo servirá desde su propia URL pública, pero la infraestructura todavía no dispone del espacio aislado, la política de mínimo privilegio ni las credenciales dedicadas que ese servicio necesita. Esta especificación declara el bucket `shop-images`, su política acotada, las credenciales dedicadas, las variables S3 de account-api, la inclusión del bucket en el respaldo y la restauración manuales y en los del ciclo de vida del clúster, la carpeta local separada de respaldo y la documentación manual de la configuración. No implementa el contrato de tienda ni la interfaz.

## Usuarios / actores

- Operador de infraestructura que despliega Minikube o Hostinger.
- account-api, que consume el endpoint S3, el bucket y las credenciales dedicadas para guardar y servir el logo de tienda.
- MinIO, que almacena los objetos.
- Desarrollador u operador que ejecuta el respaldo y la restauración de imágenes.

## Historias de usuario

- H1: Como operador quiero que exista el bucket `shop-images` para que account-api guarde los logos de tienda.
- H2: Como account-api quiero recibir el endpoint, el bucket y las credenciales S3 dedicadas para guardar y servir el logo sin configuración manual dentro del servicio.
- H3: Como operador quiero que las credenciales de tienda tengan una política de mínimo privilegio para que solo puedan tocar el bucket `shop-images`.
- H4: Como operador quiero que las imágenes de tienda se incluyan en el respaldo y la restauración manuales y en los del ciclo de vida del clúster para no perderlas al recrear el entorno.
- H5: Como operador quiero una guía en `docs/` con la configuración manual del bucket, la política y las credenciales para reproducir el entorno sin adivinar valores.
- H6: Como operador quiero que las credenciales de tienda sean dedicadas y distintas de las credenciales raíz para aislar el acceso al almacenamiento.
- H7: Como operador quiero que las imágenes de tienda se respalden en una carpeta local propia, separada de las imágenes de producto, para no mezclar objetos de buckets distintos.

## Requisitos funcionales (criterios de aceptación en EARS)

- RF-1: EL SISTEMA dispondrá del bucket `shop-images` para almacenar las imágenes de tienda.
- RF-2: EL SISTEMA mantendrá el bucket `shop-images` separado del bucket `product-images`, sin mezclar sus objetos.
- RF-3: EL SISTEMA dispondrá de la política `shop-images-rw` limitada exclusivamente al bucket `shop-images`.
- RF-4: EL SISTEMA aplicará la política `shop-images-rw` con permiso para listar, leer, escribir y borrar objetos únicamente sobre `shop-images`.
- RF-5: EL SISTEMA usará para `shop-images` credenciales dedicadas distintas de las credenciales raíz de MinIO.
- RF-6: EL SISTEMA almacenará las credenciales dedicadas de tienda en `app-secrets` como `shop-images-access-key` y `shop-images-secret-key`.
- RF-7: EL SISTEMA entregará a account-api la variable `S3_ENDPOINT` con la dirección del API S3 de MinIO del entorno.
- RF-8: EL SISTEMA entregará a account-api la variable `S3_BUCKET` con el valor `shop-images`.
- RF-9: EL SISTEMA entregará a account-api la variable `S3_ACCESS_KEY` con la clave de acceso dedicada de tienda.
- RF-10: EL SISTEMA entregará a account-api la variable `S3_SECRET_KEY` con la clave secreta dedicada de tienda.
- RF-11: CUANDO se aprovisione el entorno, EL SISTEMA creará el bucket `shop-images` de forma idempotente.
- RF-12: SI el bucket `shop-images`, la política `shop-images-rw` o el usuario dedicado ya existen, ENTONCES EL SISTEMA no los duplicará ni fallará.
- RF-13: SI faltan las credenciales dedicadas de tienda en el entorno, ENTONCES EL SISTEMA no inventará valores y el operador deberá completarlos según `docs/`.
- RF-14: EL SISTEMA incluirá el bucket `shop-images` en los comandos manuales de respaldo y restauración de imágenes.
- RF-15: CUANDO el operador destruya el clúster, EL SISTEMA respaldará los objetos de `shop-images` como parte del ciclo de vida automático antes de eliminar el entorno.
- RF-16: CUANDO el operador despliegue el entorno, EL SISTEMA restaurará los objetos faltantes de `shop-images` como parte del ciclo de vida automático.
- RF-17: CUANDO el operador ejecute el respaldo manual de imágenes, EL SISTEMA copiará los objetos de `shop-images` al destino de respaldo.
- RF-18: CUANDO el operador ejecute la restauración manual de imágenes, EL SISTEMA devolverá los objetos de `shop-images` al bucket.
- RF-19: DONDE el entorno sea Minikube, EL SISTEMA respaldará los objetos de `shop-images` en la carpeta local `media/shop-images`, separada de `media/images` de productos.
- RF-20: DONDE el entorno sea Hostinger, EL SISTEMA conservará los objetos de `shop-images` en el volumen persistente de MinIO y entregará las credenciales dedicadas mediante un secret.
- RF-21: EL SISTEMA no concederá acceso público de lectura al bucket `shop-images`.
- RF-22: EL SISTEMA reutilizará MinIO y el puerto 9000 ya permitido por la política de red, sin abrir puertos nuevos.
- RF-23: EL SISTEMA entregará la misma configuración de bucket, política y variables S3 en Minikube y Hostinger desde una definición común, sin duplicar manifiestos completos.
- RF-24: EL SISTEMA incluirá en `docs/` la configuración manual del bucket `shop-images`, la política `shop-images-rw` y las credenciales dedicadas.
- RF-25: EL SISTEMA mantendrá las credenciales de tienda fuera del repositorio en texto claro.
- RF-26: DONDE el entorno sea Hostinger, EL SISTEMA entregará las credenciales de tienda mediante un secret cifrado.

## Requisitos no funcionales

- Mínimo privilegio: las credenciales dedicadas solo pueden operar sobre el bucket `shop-images`.
- Idempotencia: repetir el aprovisionamiento no debe crear duplicados ni fallar.
- Aislamiento: bucket y credenciales de tienda son independientes de `product-images` y de las credenciales raíz de MinIO.
- Paridad Minikube / Hostinger desde una definición común, sin duplicar manifiestos completos.
- Confidencialidad: ninguna credencial de tienda aparece en claro en el repositorio ni en plantillas desplegables; en Hostinger viaja cifrada.
- Persistencia: en Hostinger los objetos viven en el volumen persistente de MinIO.
- Separación del respaldo: las copias de `shop-images` viven en `media/shop-images` y las de `product-images` en `media/images`, sin mezclarse.
- Sin acceso público: el bucket `shop-images` no se expone para lectura anónima.

## Casos límite

- El bucket `shop-images` ya existe: el aprovisionamiento no crea un duplicado ni falla.
- La política `shop-images-rw` o el usuario dedicado ya existen: el aprovisionamiento no falla ni los duplica.
- Las credenciales dedicadas de tienda no están definidas: el despliegue no las inventa y el operador debe completarlas según `docs/`.
- MinIO no está listo cuando arranca account-api: la indisponibilidad momentánea no debe corromper datos; la operación se reintenta o queda pendiente.
- Recrear el clúster Minikube: los objetos de `shop-images` se restauran automáticamente si se respaldaron antes en `media/shop-images`.
- La carpeta local `media/shop-images` no existe: se crea al respaldar sin impedir el despliegue.
- Todavía no hay logos de tienda: el bucket vacío es un estado válido.
- Nombres de objeto iguales en `product-images` y `shop-images`: no colisionan porque son buckets separados y se respaldan en carpetas distintas.
- Entorno Hostinger: los objetos persisten en el volumen de MinIO y las credenciales llegan por secret cifrado.

## Fuera de alcance

- Definir el contrato de tienda (colores, descripción, `logoUrl`) y los endpoints de account-api.
- Implementar en account-api el guardado, borrado, validación o servido del logo.
- La interfaz de panel-web y client-web, la aplicación de temas, el contraste WCAG y el preview en vivo.
- Definir formatos, tamaños máximos o validaciones del logo.
- Aprovisionar MinIO o modificar la política de red que ya permite el puerto 9000.
- Cambiar el bucket, la política o las credenciales de `product-images`.
- Fijar el valor concreto de las credenciales ni el JSON de la política más allá de su alcance al bucket.
- Exponer el bucket `shop-images` para lectura pública directa.
- Replicar los respaldos a un proveedor externo.

## Criterios de finalización

- Existe el bucket `shop-images` con la política `shop-images-rw` y credenciales dedicadas, y repetir el aprovisionamiento no duplica ni falla.
- account-api recibe `S3_ENDPOINT`, `S3_BUCKET=shop-images`, `S3_ACCESS_KEY` y `S3_SECRET_KEY` desde `app-secrets`.
- Los comandos manuales de respaldo y restauración incluyen los objetos de `shop-images`.
- El ciclo de vida automático respalda `shop-images` al destruir y restaura los faltantes al desplegar.
- Las imágenes de tienda se respaldan en `media/shop-images`, separadas de `media/images` de productos.
- `docs/` describe la configuración manual del bucket, la política y las credenciales de tienda.
- `make validate` termina en verde tras los cambios de manifiestos.
- Comprobado que las credenciales de tienda no aparecen en claro en el repositorio.
- En Hostinger los objetos de `shop-images` persisten en el volumen de MinIO y las credenciales llegan por secret cifrado.

## Decisiones resueltas

- D1 (antes RF-14, antes duda abierta 1): El bucket `shop-images` entra en el respaldo y la restauración automáticos del ciclo de vida del clúster, al destruir y al desplegar, además de los comandos manuales. Se refleja en RF-14, RF-15 y RF-16.
- D2 (antes RF-17, antes duda abierta 2): Las imágenes de tienda se respaldan en una carpeta local separada `media/shop-images`, distinta de `media/images` de productos. Se refleja en RF-19 y en los requisitos no funcionales de separación del respaldo.

## Dudas abiertas

Ninguna
