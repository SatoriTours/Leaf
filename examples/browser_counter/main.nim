## The desktop and browser entries import the same counter factory.
import std/dom
from ../counter import counterApp
from leaf/backend import compatible
import leaf/backends/browser_dom

let counterMount* = mountDom(document.getElementById("leaf-root"), counterApp(), compatible)
