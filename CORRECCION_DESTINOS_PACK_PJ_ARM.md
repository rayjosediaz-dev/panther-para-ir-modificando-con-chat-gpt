# Corrección de destinos PACK / PJ / ARM

Panther iOS ahora filtra los patches devueltos por `/v1/patches` según su propiedad `category` y la pestaña activa. Las categorías históricas Head, Cuello, Pecho y Sintura siguen en PACK. PJ y ARM contienen solo archivos etiquetados con su propia categoría. El backend ultimo-server ya recibe `category` al subir archivos desde Admin y devuelve ese campo en el catálogo autorizado de cada key.

No se cambia la lógica de autorización por key ni el contenido de los archivos .3105. Para aplicar la corrección, recompilar Panther iOS a partir de este ZIP.
